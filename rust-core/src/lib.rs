//! Sprout AI: deterministic domain logic shared by Flutter FFI and the MongoDB API.
//! The host supplies the clock. No clock, network, database or credentials in the core.
mod account;
mod care;
mod calendar;
mod ffi;
mod health;
mod schedule;
pub use ffi::*;
use serde_json::{json, Value as V};

pub const DAY: i64 = 86_400_000;
pub const WEEK: i64 = DAY * 7;
const DUE_MAX: i64 = 8_640_000_000_000_000;
pub type Reply = Result<V, String>;

fn number(v: &V) -> Option<f64> {
    let n = v.as_f64().or_else(|| v.as_str()?.trim().parse().ok())?;
    n.is_finite().then_some(n)
}
fn timestamp(v: &V) -> Option<i64> {
    v.as_i64().filter(|t| (-DUE_MAX..=DUE_MAX).contains(t))
}
fn instant(v: &V) -> Result<i64, String> {
    timestamp(v).ok_or_else(|| "Некорректная дата".to_owned())
}
fn text(v: &V, fallback: &str) -> String {
    v.as_str().unwrap_or(fallback).to_owned()
}
fn bounded(v: &V, fallback: i64, max: i64) -> i64 {
    number(v)
        .filter(|&x| x > 0.0)
        .map(|x| (x.round() as i64).clamp(1, max))
        .unwrap_or(fallback)
}
fn strings(v: &V) -> V {
    V::Array(
        v.as_array()
            .into_iter()
            .flatten()
            .filter_map(V::as_str)
            .map(str::trim)
            .filter(|s| !s.is_empty())
            .map(V::from)
            .collect(),
    )
}

pub fn dispatch(command: &str, data: &V) -> Reply {
    match command {
        "info" => Ok(json!({"abi":1,"version":env!("CARGO_PKG_VERSION"),"weekDays":7})),
        "civilDayDistance" => calendar::day_distance(data),
        "care" => care::normalize(data, false),
        "validateCare" => care::normalize(data, true),
        "changedFields" => care::changed(data),
        "due" => care::due(data),
        "apply" => health::apply(data),
        "diagnosis" => Ok(health::diagnosis(data)),
        "snapshot" => Ok(health::snapshot(data)),
        "analysis" => health::analysis(data),
        "weeks" => schedule::weeks(data),
        "reminderId" => Ok(json!(schedule::notification_id(
            data.as_str().ok_or("Ожидался ключ")?
        ))),
        "reminders" => schedule::reminders(data),
        "localDecision" => schedule::local_decision(data),
        "remoteDecision" => schedule::remote_decision(data),
        "tasks" => schedule::tasks(data),
        "quota" => account::quota(data),
        "pro" => account::pro(data).map(V::Bool),
        "session" => account::session(data),
        "profile" => account::profile(data),
        "cleanText" => account::clean_text(data),
        "deliver" => schedule::deliver(data),
        "snooze" => schedule::snooze(data),
        "like" => account::like(data),
        "page" => Ok(json!(number(data)
            .filter(|n| n.fract() == 0.)
            .unwrap_or(1.)
            .clamp(1., 1_000_000.) as i64)),
        _ => Err("Неизвестная операция".into()),
    }
}

pub fn run_bytes(bytes: &[u8]) -> Vec<u8> {
    let result = serde_json::from_slice::<V>(bytes)
        .map_err(|_| "Неверный JSON".to_owned())
        .and_then(|input| dispatch(input["op"].as_str().unwrap_or_default(), &input["data"]));
    match result {
        Ok(ok) => json!({"ok":ok}),
        Err(error) => json!({"error":error}),
    }
    .to_string()
    .into_bytes()
}
