use super::*;
use crate::care::FIELDS;

fn status(result: &V) -> &'static str {
    if result["isHealthy"] == true {
        "thriving"
    } else if number(&result["healthScore"]).unwrap_or(0.) >= 50. {
        "needs_attention"
    } else {
        "sick"
    }
}
fn trend(previous: &V, current: &V) -> V {
    let (Some(before), Some(after)) = (number(previous), number(current)) else {
        return V::Null;
    };
    json!(if after > before + 2. {
        "up"
    } else if after < before - 2. {
        "down"
    } else {
        "same"
    })
}
pub fn analysis(result: &V) -> Reply {
    let Some(is_plant) = result["isPlant"].as_bool() else {
        return Err("ИИ вернул некорректный анализ".into());
    };
    let mut output = result.clone();
    output["nextCheckupDays"] = json!(7);
    if !is_plant {
        return Ok(
            json!({"isPlant":false,"nextCheckupDays":7,"isHealthy":false,
        "healthScore":0, "species":"","commonName":"","diagnosis":{"title":"","description":"","confidence":0},
        "treatmentPlan":[], "growthAdvice":[], "progressNote":"","careAdvice":{}}),
        );
    }
    let score = number(&result["healthScore"])
        .ok_or("ИИ не вернул оценку здоровья")?
        .round()
        .clamp(0., 100.) as i64;
    let bands = [
        ("none", 85, 100),
        ("mild", 70, 84),
        ("moderate", 50, 69),
        ("severe", 30, 49),
        ("critical", 0, 29),
    ];
    let reported = text(&result["severity"], "").to_ascii_lowercase();
    let mut band = bands
        .iter()
        .find(|(key, _, _)| *key == reported)
        .or_else(|| bands.iter().find(|(_, min, _)| score >= *min))
        .unwrap_or(&bands[4]);
    if band.0 == "none" && result["isHealthy"] == false {
        band = &bands[1];
    }
    let healthy = band.0 == "none";
    output["severity"] = json!(band.0);
    output["isHealthy"] = json!(healthy);
    output["healthScore"] = json!(score.clamp(band.1, band.2));
    let diag = &result["diagnosis"];
    let default_title = if healthy {
        "Здоровое растение"
    } else {
        "Нужен уход"
    };
    let title = diag["title"]
        .as_str()
        .filter(|s| !s.trim().is_empty())
        .unwrap_or(default_title);
    output["diagnosis"] = json!({"title":title,
        "description":text(&diag["description"],""),
        "confidence":number(&diag["confidence"]).unwrap_or_default().clamp(0.,1.)});
    output["treatmentPlan"] = if healthy {
        json!([])
    } else {
        strings(&result["treatmentPlan"])
    };
    output["growthAdvice"] = strings(&result["growthAdvice"]);
    for key in ["commonName", "species", "progressNote"] {
        output[key] = json!(text(&result[key], ""));
    }
    let advice = &result["careAdvice"];
    let parsed = care::normalize(advice, false)?;
    let mut normalized = if advice.is_object() {
        advice.clone()
    } else {
        json!({})
    };
    for key in [
        "waterAmountMl",
        "wateringIntervalDays",
        "fertilizerIntervalDays",
    ] {
        normalized[key] = parsed[key].clone();
    }
    // Unknown advice must not overwrite a previously measured value.
    for key in ["light", "watering", "fertilizer", "temperature"] {
        if !advice[key].is_string() {
            normalized.as_object_mut().unwrap().remove(key);
        }
    }
    output["careAdvice"] = normalized;
    Ok(output)
}

pub fn diagnosis(result: &V) -> V {
    json!({"isHealthy":result["isHealthy"]==true,"title":text(&result["diagnosis"]["title"],""),
        "description":text(&result["diagnosis"]["description"],""),
        "confidence":number(&result["diagnosis"]["confidence"]).unwrap_or_default().clamp(0.,1.),
        "treatmentPlan":if result["isHealthy"]==true { json!([]) } else {strings(&result["treatmentPlan"])} })
}

pub fn snapshot(data: &V) -> V {
    let result = &data["result"];
    let diag = diagnosis(result);
    let note = text(&result["progressNote"], "");
    json!({"healthScore":result["healthScore"],"healthStatus":status(result),
        "diagnosisTitle":diag["title"],"diagnosisDescription":diag["description"],
        "analysis":if note.is_empty(){diag["description"].clone()}else{V::from(note)},
        "trend":trend(&data["previous"],&result["healthScore"])})
}

pub fn apply(data: &V) -> Reply {
    let result = &data["result"];
    if result["isPlant"] != true {
        return Ok(V::Null);
    }
    let now = instant(&data["now"])?;
    let score = number(&result["healthScore"])
        .filter(|x| (0.0..=100.0).contains(x))
        .ok_or("ИИ не вернул оценку здоровья")?
        .round() as i64;
    let mut patch = json!({"previousHealthScore":data["previous"],"healthScore":score,
        "healthStatus":status(result),"lastDiagnosis":diagnosis(result),
        "healthTrend":trend(&data["previous"],&json!(score)),"lastProgressNote":text(&result["progressNote"],""),
        "lastCheckupAt":now,"nextCheckupAt":(now+WEEK).min(DUE_MAX),
        "lastCheckupNotifiedAt":null,"lastCheckupDeliveredAt":null});
    if let Some(species) = result["species"].as_str().filter(|s| !s.trim().is_empty()) {
        patch["species"] = json!(species);
    }
    if let Some(stage) = result["growthStage"].as_str().filter(|s| {
        matches!(
            *s,
            "seed" | "sprout" | "seedling" | "growing" | "mature" | "flowering"
        )
    }) {
        patch["stage"] = json!(stage);
    }
    let advice = &result["careAdvice"];
    let mut changed = json!({"checkupIntervalDays":7});
    for field in FIELDS {
        if data["manual"]
            .as_array()
            .is_some_and(|v| v.iter().any(|k| k == field))
        {
            continue;
        }
        if matches!(field, "light" | "temperature") {
            if let Some(value) = advice[field]
                .as_str()
                .map(str::trim)
                .filter(|s| !s.is_empty())
            {
                changed[field] = json!(value.chars().take(500).collect::<String>());
            }
        } else if number(&advice[field]).is_some_and(|n| n > 0.) {
            changed[field] = json!(bounded(
                &advice[field],
                7,
                if field == "waterAmountMl" {
                    100_000
                } else {
                    365
                }
            ));
        }
    }
    patch["care"] = changed;
    Ok(patch)
}
