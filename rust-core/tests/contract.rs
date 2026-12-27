use serde_json::{json, Value};
use sprout_core::{
    dispatch, run_bytes, sprout_abi, sprout_alloc, sprout_free, sprout_run, DAY, WEEK,
};

fn run(op: &str, payload: Value) -> Value {
    dispatch(op, &payload).unwrap()
}
#[test]
fn original_notification_ids_survive_and_collisions_do_not_drop_a_plant() {
    assert_eq!(
        run("reminderId", json!("111111111111111111111111:watering")),
        887183800
    );
    assert_eq!(run("reminderId", json!("🌿:checkup")), 1022477503);
    let a = json!({"id":"c52a8be632c14c3d3bbc2955","due":[1]});
    let b = json!({"id":"72803ba091cb55cd784f959e","due":[2]});
    let original = run("reminders", json!([a, b]));
    let reversed = run("reminders", json!([b, a]));
    assert_ne!(original[0][2], original[1][2]);
    assert_eq!(original[0][2], reversed[0][2]);
    assert_eq!(original[1][2], reversed[1][2]);
}
#[test]
fn filter_disabled_deduplicate_and_prioritize_earliest_sixty() {
    let mut rows: Vec<_> = (1..=100)
        .rev()
        .map(|i| json!({"id":i.to_string(),"due":[i,0,null],"enabled":{"fertilizing":false}}))
        .collect();
    rows.push(json!({"id":"1","due":[5]}));
    let result = run("reminders", json!(rows));
    let list = result.as_array().unwrap();
    assert_eq!(list.len(), 60);
    for (i, row) in list.iter().enumerate() {
        assert_eq!(row[1], "watering");
        assert_eq!(row[0], 99 - i);
    }
}
#[test]
fn future_alarms_lost_by_os_are_restored_but_past_cycles_are_not_rearmed() {
    let req = json!({"now":7,"due":8,"same":true,"pending":false});
    assert_eq!(run("localDecision", req), 8);
    assert_eq!(
        run("localDecision", json!({"now":8,"due":8,"same":true})),
        Value::Null
    );
    assert_eq!(
        run("localDecision", json!({"now":8,"due":8,"same":false})),
        60008
    );
    for ready in [false, true] {
        for permitted in [false, true] {
            for registered in [false, true] {
                for enabled in [false, true] {
                    let flag = run(
                        "remoteDecision",
                        json!({"ready":ready,"permitted":permitted,"registered":registered,"enabled":enabled}),
                    );
                    assert_eq!(flag, ready && permitted && registered && enabled);
                }
            }
        }
    }
}
#[test]
fn due_snooze_and_weekly_scheduling_preserve_care() {
    assert_eq!(
        run("due", json!({"base":10,"days":2,"snooze":4*DAY})),
        4 * DAY
    );
    assert_eq!(
        run("due", json!({"base":10,"checkup":true,"explicit":14*DAY})),
        WEEK + 10
    );
    assert_eq!(
        run("due", json!({"base":10,"checkup":true,"explicit":3*DAY})),
        3 * DAY
    );
    assert_eq!(
        run("snooze", json!({"previous":28*DAY,"now":0,"days":1})),
        28 * DAY
    );
    assert!(dispatch("snooze", &json!({"now":0,"days":0})).is_err());
    assert_eq!(run("deliver", json!({"sent":9,"due":10,"now":10})), true);
    assert_eq!(run("deliver", json!({"sent":10,"due":10,"now":10})), false);
}
#[test]
fn week_stability_duplicates_offsets_gaps_notes_and_future() {
    let mut req = json!({"start":0,"now":WEEK*3,"entries":[[WEEK*2,true],[0,true],[WEEK*2,true],[WEEK*4,true],[WEEK,false]]});
    let out = run("weeks", req.clone());
    assert_eq!(out[1], json!([WEEK, 2 * WEEK, "missed", []]));
    assert_eq!(out[2], json!([2 * WEEK, 3 * WEEK, "recorded", [0, 2]]));
    assert_eq!(out[3][2], "upcoming");
    req["notes"] = json!(true);
    assert_eq!(run("weeks", req)[1], json!([WEEK, 2 * WEEK, "missed", [4]]));
    assert!(dispatch(
        "weeks",
        &json!({"start":-8_640_000_000_000_000i64,"now":1,"entries":[]})
    )
    .is_err());
}
#[test]
fn journal_handles_many_photos_on_the_same_day_without_losing_indices() {
    let entries: Vec<_> = (0..10000).map(|i| json!([i % 300, true])).collect();
    let history = run("weeks", json!({"start":0,"now":300,"entries":entries}));
    assert_eq!(history[0][3].as_array().unwrap().len(), 10000);
    assert_eq!(history[0][3][1], 300);
}
#[test]
fn care_update_accepts_client_strings_but_rejects_partial_invalid_values() {
    let valid = run(
        "validateCare",
        json!({"waterAmountMl":"100000","checkupIntervalDays":30,"light":" Ярко "}),
    );
    assert_eq!(
        valid,
        json!({"waterAmountMl":100000,"checkupIntervalDays":7,"light":"Ярко"})
    );
    for value in [
        json!(0),
        json!(100001),
        json!(1.2),
        json!([]),
        json!(""),
        json!("nan"),
        json!(true),
    ] {
        assert!(dispatch("validateCare", &json!({"waterAmountMl":value})).is_err());
    }
    assert_eq!(
        run(
            "changedFields",
            json!({"current":{"light":"A","waterAmountMl":150},"updates":{"light":"A","waterAmountMl":300}})
        ),
        json!(["waterAmountMl"])
    );
}
#[test]
fn diagnosis_sanitizes_llm_output_without_erasing_pinned_fields() {
    let reported = json!({"isPlant":true,"healthScore":97,"severity":"moderate","isHealthy":true,
            "diagnosis":{"title":"Тень","confidence":2.2},"treatmentPlan":[" Проверить ","",null],
            "careAdvice":{"waterAmountMl":500,"light":"У окна","temperature":null}});
    let result = run("analysis", reported);
    assert_eq!(result["healthScore"], 69);
    assert_eq!(result["isHealthy"], false);
    assert_eq!(result["diagnosis"]["confidence"], 1.0);
    assert_eq!(result["treatmentPlan"], json!(["Проверить"]));
    let patch = run(
        "apply",
        json!({"now":100,"previous":55,"manual":["waterAmountMl","light"],"result":result}),
    );
    assert_eq!(patch["healthTrend"], "up");
    assert_eq!(patch["nextCheckupAt"], 100 + WEEK);
    for k in ["temperature", "waterAmountMl", "light"] {
        assert!(patch["care"].get(k).is_none());
    }
    assert!(dispatch("analysis", &json!({"isPlant":true})).is_err());
    assert_eq!(
        run("apply", json!({"result":{"isPlant":false}})),
        Value::Null
    );
}
#[test]
fn every_score_has_consistent_severity_and_recovery_clears_treatment() {
    for n in 0..=100 {
        let result = run(
            "analysis",
            json!({"isPlant":true,"healthScore":n,"treatmentPlan":["осмотр"]}),
        );
        assert_eq!(result["isHealthy"], n >= 85);
        assert_eq!(
            result["treatmentPlan"].as_array().unwrap().is_empty(),
            n >= 85
        );
        assert_eq!(
            result["severity"],
            match n {
                0..=29 => "critical",
                30..=49 => "severe",
                50..=69 => "moderate",
                70..=84 => "mild",
                _ => "none",
            }
        );
    }
}
#[test]
fn pro_expiry_and_missing_values_cannot_grant_unlimited() {
    let clock = 10000;
    for until in [json!(clock), json!(0), json!("broken")] {
        let q = run(
            "quota",
            json!({"plan":"pro","until":until,"now":clock,"limit":5,"used":7}),
        );
        assert_eq!(q["plan"], "free");
        assert_eq!(q["remaining"], 0);
    }
    assert_eq!(
        run("quota", json!({"plan":"pro","now":clock}))["remaining"],
        Value::Null
    );
    assert_eq!(run("quota", json!({"now":clock,"used":2}))["remaining"], 3);
}
#[test]
fn account_rotation_is_bounded_to_one_replay_and_matches_only_exact_paths() {
    let mut req = json!({"path":"/api/auth/login?abc","status":401});
    assert_eq!(run("session", req.clone()), "public");
    req["path"] = json!("/api/other/auth/login");
    assert_eq!(run("session", req.clone()), "refresh");
    req["rotated"] = json!(true);
    assert_eq!(run("session", req.clone()), "retry");
    req["retried"] = json!(true);
    assert_eq!(run("session", req.clone()), "pass");
    req["stale"] = json!(true);
    assert_eq!(run("session", req), "cancel");
}
#[test]
fn task_counts_and_authoritative_likes_never_go_negative() {
    assert_eq!(
        run("tasks", json!([7, 0, 2])),
        json!({"pending":[0,2],"thirsty":[0],"fertilizer":[0,2],"checkups":[0],"count":4})
    );
    assert_eq!(
        run("like", json!({"liked":true,"count":0}))["likesCount"],
        0
    );
    assert_eq!(
        run(
            "like",
            json!({"liked":false,"count":5,"server":{"likesCount":15,"likedByMe":true}})
        )["likesCount"],
        15
    );
}
#[test]
fn utf8_ffi_is_bounded_reports_errors_and_survives_repeated_allocation() {
    assert_eq!(sprout_abi(), 1);
    assert!(sprout_alloc(0).is_null());
    assert!(sprout_alloc(4 * 1024 * 1024 + 1).is_null());
    let malformed: Value = serde_json::from_slice(&run_bytes(&[0xff])).unwrap();
    assert!(malformed["error"].is_string());
    let body = json!({"op":"cleanText","data":"  Өсімдік 🌱 "}).to_string();
    let size = body.len() as u32;
    for _ in 0..1000 {
        let input = sprout_alloc(size);
        assert!(!input.is_null());
        // SAFETY: allocations originate at this ABI with the exact lengths verified above.
        unsafe {
            std::ptr::copy_nonoverlapping(body.as_ptr(), input, size as usize);
            let out = sprout_run(input, size);
            assert!(!out.is_null());
            let bytes = std::slice::from_raw_parts(out, 4);
            let length = u32::from_le_bytes(bytes.try_into().unwrap());
            let data = std::slice::from_raw_parts(out.add(4), length as usize);
            assert_eq!(
                serde_json::from_slice::<Value>(data).unwrap()["ok"],
                "Өсімдік 🌱"
            );
            sprout_free(out, length + 4);
            sprout_free(input, size);
        }
    }
}
