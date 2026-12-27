use serde_json::json;
use sprout_core::dispatch;

#[test]
fn civil_dates_cover_leap_centuries_and_boundaries() {
    for (a,b,n) in [([2000,2,28],[2000,3,1],2),([1900,2,28],[1900,3,1],1),
        ([2026,12,31],[2027,1,1],1),([0,2,28],[0,3,1],2),
        ([-1,12,31],[0,1,1],1),([2026,11,1],[2026,11,1],0)] {
        assert_eq!(dispatch("civilDayDistance",&json!([a,b])).unwrap(),json!(n));
        assert_eq!(dispatch("civilDayDistance",&json!([b,a])).unwrap(),json!(-n));
    }
}
#[test]
fn civil_dates_do_not_silently_normalize_invalid_days() {
    for date in [json!([2025,2,29]),json!([2024,2,30]),json!([1900,2,29]),
            json!([2025,0,1]),json!([2025,9,31]),json!([0]),json!([300001,1,1])] {
        assert!(dispatch("civilDayDistance",&json!([[2026,1,1],date])).is_err());
    }
}
