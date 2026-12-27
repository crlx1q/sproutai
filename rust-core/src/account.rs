use super::*;

pub fn pro(v: &V) -> Result<bool, String> {
    let now = instant(&v["now"])?;
    Ok(v["plan"] == "pro"
        && (v["until"].is_null() || timestamp(&v["until"]).is_some_and(|until| until > now)))
}
pub fn quota(v: &V) -> Reply {
    let pro = pro(v)?;
    let used = number(&v["used"]).unwrap_or(0.).clamp(0., i32::MAX as f64) as i64;
    if pro {
        return Ok(json!({"plan":"pro","limit":null,"used":used,"remaining":null}));
    }
    let limit = number(&v["limit"]).unwrap_or(5.).clamp(0., i32::MAX as f64) as i64;
    // Server values are authoritative; older servers can omit remaining.
    let remaining = number(&v["remaining"])
        .map(|r| (r as i64).clamp(0, limit))
        .unwrap_or_else(|| (limit - used).max(0));
    Ok(json!({"plan":"free","limit":limit,"used":used,"remaining":remaining}))
}
pub fn session(v: &V) -> Reply {
    let path = v["path"]
        .as_str()
        .unwrap_or("")
        .split('?')
        .next()
        .unwrap_or("");
    let public = matches!(
        path,
        "/api/auth/login" | "/api/auth/register" | "/api/auth/refresh"
    );
    let action = if v["stale"] == true {
        "cancel"
    } else if public {
        "public"
    } else if v["status"] == 401 && v["retried"] != true {
        if v["rotated"] == true {
            "retry"
        } else {
            "refresh"
        }
    } else {
        "pass"
    };
    Ok(json!(action))
}
pub fn like(v: &V) -> Reply {
    let current = (number(&v["count"]).unwrap_or(0.) as i64).clamp(0, i32::MAX as i64);
    let liked = v["liked"] == true;
    let observed = &v["server"];
    let is_final = observed["likedByMe"].is_boolean() && observed["likesCount"].as_i64().is_some();
    let result = if is_final {
        observed["likedByMe"] == true
    } else {
        !liked
    };
    let count = if is_final {
        observed["likesCount"].as_i64().unwrap_or(current).max(0)
    } else if liked {
        (current - 1).max(0)
    } else {
        current + 1
    };
    Ok(json!({"likedByMe":result,"likesCount":count}))
}

/// Canonicalize public profile fields only; raw passwords and JWTs never cross the ABI.
pub fn profile(v: &V) -> Reply {
    let email = v["email"].as_str().unwrap_or("").trim().to_lowercase();
    let name = v["name"].as_str().unwrap_or("").trim();
    if v["register"] == true {
        let (local, domain) = email.split_once('@').ok_or("Введите корректный email")?;
        if local.is_empty()
            || domain.is_empty()
            || domain.contains('@')
            || email.chars().any(char::is_whitespace)
            || email.len() > 254
        {
            return Err("Введите корректный email".into());
        }
        if name.is_empty() || name.chars().count() > 100 {
            return Err("Укажите имя до 100 символов".into());
        }
    }
    Ok(json!({"email":email,"name":name}))
}

/// Keep maps that are shared across hosts restricted to transport fields.
pub fn clean_text(v: &V) -> Reply {
    let value = v.as_str().unwrap_or("").trim();
    if value.is_empty() {
        return Err("Введите текст".into());
    }
    Ok(json!(value))
}
