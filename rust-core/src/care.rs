use super::*;

const NUMERIC: [(&str, i64, i64); 3] = [
    ("wateringIntervalDays", 7, 365),
    ("fertilizerIntervalDays", 30, 365),
    ("waterAmountMl", 250, 100_000),
];
pub const FIELDS: [&str; 5] = [
    "wateringIntervalDays",
    "waterAmountMl",
    "fertilizerIntervalDays",
    "light",
    "temperature",
];

pub fn normalize(input: &V, strict: bool) -> Reply {
    if strict && !input.is_object() {
        return Err("Некорректный формат ухода".into());
    }
    let mut output = json!({"checkupIntervalDays":7});
    for (key, default, max) in NUMERIC {
        if strict {
            if let Some(value) = input.get(key) {
                let parsed = number(value)
                    .filter(|n| n.fract() == 0. && *n >= 1. && *n <= max as f64)
                    .ok_or_else(|| format!("Некорректное значение {key}"))?;
                output[key] = V::from(parsed as i64);
            }
        } else {
            output[key] = V::from(bounded(&input[key], default, max));
        }
    }
    for (key, default) in [("light", "Непрямой свет"), ("temperature", "18-24°C")] {
        if strict {
            if let Some(value) = input.get(key) {
                let s = value
                    .as_str()
                    .ok_or_else(|| format!("Некорректное значение {key}"))?;
                output[key] = V::from(s.trim().chars().take(500).collect::<String>());
            }
        } else {
            output[key] = V::from(text(&input[key], default));
        }
    }
    Ok(output)
}

pub fn changed(data: &V) -> Reply {
    Ok(V::Array(
        FIELDS
            .into_iter()
            .filter(|k| {
                data["updates"].get(*k).is_some() && data["current"][*k] != data["updates"][*k]
            })
            .map(V::from)
            .collect(),
    ))
}

pub fn due(data: &V) -> Reply {
    let base = timestamp(&data["base"])
        .or_else(|| timestamp(&data["now"]))
        .ok_or("Некорректная дата")?;
    let days = if data["checkup"] == true {
        7
    } else {
        bounded(&data["days"], 7, 365)
    };
    let mut due = (base + days * DAY).min(DUE_MAX);
    if data["checkup"] == true {
        // A previous 14/30 day cadence becomes weekly; keep any earlier explicit check.
        if let Some(earlier) = timestamp(&data["explicit"]) {
            due = due.min(earlier);
        }
    } else if let Some(snooze) = timestamp(&data["snooze"]) {
        due = due.max(snooze);
    }
    Ok(json!(due))
}
