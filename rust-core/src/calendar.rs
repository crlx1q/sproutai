//! Signed distance in *civil calendar days*. The host converts each instant
//! to the user's local year/month/day; no UTC offset or 24-hour rounding.
use crate::{Reply, V};
use serde_json::json;

fn ordinal(v: &V) -> Result<i64, String> {
    let a = v.as_array().filter(|a| a.len() == 3).ok_or("Некорректная дата")?;
    let y = a[0].as_i64().filter(|v| (-300000..=300000).contains(v)).ok_or("Некорректный год")?;
    let m = a[1].as_i64().filter(|v| (1..=12).contains(v)).ok_or("Некорректный месяц")?;
    let leap = y.rem_euclid(4) == 0 && (y.rem_euclid(100) != 0 || y.rem_euclid(400) == 0);
    let limit = match m {2 if leap => 29, 2 => 28, 4|6|9|11 => 30, _ => 31};
    let d = a[2].as_i64().filter(|v| (1..=limit).contains(v)).ok_or("Некорректный день")?;
    // Split at March so all leap-day corrections come at year end.
    let year = if m <= 2 { y - 1 } else { y };
    let month = (m + 9) % 12;
    Ok(365 * year + year.div_euclid(4) - year.div_euclid(100) +
       year.div_euclid(400) + (153 * month + 2) / 5 + d - 1)
}

pub(crate) fn day_distance(v: &V) -> Reply {
    let a = v.as_array().filter(|v| v.len() == 2).ok_or("Ожидались две даты")?;
    Ok(json!(ordinal(&a[1])? - ordinal(&a[0])?))
}
