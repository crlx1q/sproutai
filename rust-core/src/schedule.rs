use super::*;
use std::collections::{BTreeMap, BTreeSet};

/// Compact indices: medical notes, file URLs and photos never cross the boundary.
pub fn weeks(data: &V) -> Reply {
    let now = instant(&data["now"])?;
    let mut start = timestamp(&data["start"]).unwrap_or(now).min(now);
    let mut ordered: Vec<_> = data["entries"]
        .as_array()
        .ok_or("Ожидался дневник")?
        .iter()
        .enumerate()
        .filter_map(|(i, entry)| {
            let at = timestamp(&entry[0])?;
            let photo = entry[1] == true;
            (at <= now && (photo || data["notes"] == true)).then_some((at, i, photo))
        })
        .collect();
    // An old server might lack a creation date. Keep real earlier observations.
    ordered.sort_unstable_by_key(|&(t, i, _)| (t, i));
    if data["notes"] == true || timestamp(&data["start"]).is_none() {
        if let Some(&(time, _, _)) = ordered.first() {
            start = start.min(time);
        }
    }
    let count = ((now - start) / WEEK) + 1;
    // No unbounded allocation for malformed timestamps from a legacy database.
    if count > 52_200 {
        return Err("Слишком длинная история: проверьте дату создания растения".into());
    }
    let mut buckets = Vec::with_capacity(count as usize);
    let mut cursor = 0;
    for week in 0..count {
        let from = start + week * WEEK;
        let end = (from + WEEK).min(DUE_MAX);
        let mut ix = vec![];
        let mut photo = false;
        while let Some(&(t, i, has)) = ordered.get(cursor) {
            if t >= end {
                break;
            }
            ix.push(i);
            photo |= has;
            cursor += 1;
        }
        let status = if photo {
            "recorded"
        } else if week + 1 == count {
            "upcoming"
        } else {
            "missed"
        };
        buckets.push(json!([from, end, status, ix]));
    }
    Ok(V::Array(buckets))
}

const OFFSET: u32 = 0x2000_0000;
const MASK: u32 = 0x3fff_ffff;
pub fn notification_id(key: &str) -> u32 {
    // FNV-1a over Dart UTF-16 code units preserves IDs through an upgrade.
    OFFSET
        + (key.encode_utf16().fold(0x811c9dc5u32, |h, ch| {
            (h ^ (ch as u32)).wrapping_mul(0x01000193)
        }) & MASK)
}
pub fn reminders(data: &V) -> Reply {
    let mut unique = BTreeMap::new();
    for (idx, row) in data
        .as_array()
        .ok_or("Ожидался список растений")?
        .iter()
        .enumerate()
    {
        let Some(key) = row["id"].as_str() else {
            continue;
        };
        for (i, k) in ["watering", "fertilizing", "checkup"].iter().enumerate() {
            if row["enabled"][*k] == false {
                continue;
            }
            if let Some(at) = timestamp(&row["due"][i]) {
                let entry = unique.entry((key, *k)).or_insert((at, idx));
                if entry.0 > at {
                    *entry = (at, idx);
                }
            }
        }
    }
    let mut ids = BTreeSet::new();
    let mut slots = vec![];
    // Stable regardless of dashboard order. Resolve the rare hash collision instead of losing a reminder.
    for ((plant, kind), (due, index)) in unique {
        let mut id = notification_id(&format!("{plant}:{kind}"));
        while !ids.insert(id) {
            id = OFFSET + ((id - OFFSET + 1) & MASK);
        }
        slots.push((due, id, index, kind));
    }
    slots.sort_unstable();
    Ok(V::Array(
        slots
            .into_iter()
            .take(60)
            .map(|(_, id, index, kind)| json!([index, kind, id]))
            .collect(),
    ))
}
pub fn local_decision(v: &V) -> Reply {
    let due = instant(&v["due"])?;
    let now = instant(&v["now"])?;
    // A missing *future* request means OS cleanup/reboot, not an already fired cycle.
    if v["same"] == true
        && ((v["pending"] == true && v["sameTitle"] == true)
            || (v["pending"] != true && due <= now))
    {
        return Ok(V::Null);
    }
    Ok(if due > now {
        json!(due)
    } else {
        json!(now + 60_000)
    })
}
pub fn remote_decision(v: &V) -> Reply {
    Ok(json!(
        v["ready"] == true
            && v["permitted"] == true
            && v["registered"] == true
            && v["enabled"] == true
    ))
}
pub fn tasks(v: &V) -> Reply {
    let mut pending = vec![];
    let mut thirsty = vec![];
    let mut fertilizer = vec![];
    let mut checkups = vec![];
    let mut count = 0;
    for (idx, flags) in v
        .as_array()
        .ok_or("Ожидался список задач")?
        .iter()
        .enumerate()
    {
        let bits = flags.as_u64().unwrap_or(0) & 7;
        if bits != 0 {
            pending.push(idx);
        }
        if bits & 1 != 0 {
            thirsty.push(idx);
        }
        if bits & 2 != 0 {
            fertilizer.push(idx);
        }
        if bits & 4 != 0 {
            checkups.push(idx);
        }
        count += bits.count_ones();
    }
    Ok(
        json!({"pending":pending,"thirsty":thirsty,"fertilizer":fertilizer,"checkups":checkups,"count":count}),
    )
}

/// Notification claims are atomic in Mongo. This is the common preflight decision.
pub fn deliver(v: &V) -> Reply {
    let Some(due) = timestamp(&v["due"]) else {
        return Ok(json!(false));
    };
    Ok(json!(
        due <= instant(&v["now"])?
            && v["disabled"] != true
            && timestamp(&v["sent"]).is_none_or(|at| at < due)
    ))
}

pub fn snooze(v: &V) -> Reply {
    let now = instant(&v["now"])?;
    let days = number(&v["days"])
        .filter(|n| n.fract() == 0. && (1.0..=30.0).contains(n))
        .ok_or("Укажите срок от 1 до 30 дней")? as i64;
    let at = (now + days * DAY).min(DUE_MAX);
    Ok(json!(timestamp(&v["previous"]).unwrap_or(at).max(at)))
}
