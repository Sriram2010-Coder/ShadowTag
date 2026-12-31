use worker::{
    console_error, Env, Fetch, Headers, Method, Request, RequestInit, RequestRedirect,
};

fn get_secret_or_var(env: &Env, key: &str) -> Option<String> {
    if let Ok(s) = env.secret(key) {
        let v = s.to_string().trim().to_string();
        if !v.is_empty() {
            return Some(v);
        }
    }
    if let Ok(v) = env.var(key) {
        let s = v.to_string().trim().to_string();
        if !s.is_empty() {
            return Some(s);
        }
    }
    None
}

pub fn is_email_configured(env: &Env) -> bool {
    get_secret_or_var(env, "EMAIL_WEBHOOK_URL").is_some()
        || get_secret_or_var(env, "BREVO_API_KEY").is_some()
        || get_secret_or_var(env, "RESEND_API_KEY").is_some()
}

pub fn escape_html(raw: &str) -> String {
    let mut out = String::with_capacity(raw.len());
    for ch in raw.chars() {
        match ch {
            '&' => out.push_str("&amp;"),
            '<' => out.push_str("&lt;"),
            '>' => out.push_str("&gt;"),
            '"' => out.push_str("&quot;"),
            '\'' => out.push_str("&#39;"),
            _ => out.push(ch),
        }
    }
    out
}

pub fn render_otp_html(nickname: &str, otp: &str) -> String {
    let safe_nick = escape_html(if nickname.trim().is_empty() {
        "Agent"
    } else {
        nickname.trim()
    });
    let safe_otp = escape_html(otp);
    format!(
        r#"<div style="font-family:system-ui,-apple-system,sans-serif;background:#090707;color:#f5f2f0;padding:28px 20px;border-radius:16px;max-width:480px;margin:0 auto;border:1px solid #2b2626;">
  <div style="font-size:11px;font-weight:800;letter-spacing:2px;color:#FF2E23;margin-bottom:8px;">SHADOWTAG SECURITY</div>
  <h2 style="margin:0 0 12px;color:#ffffff;font-size:22px;">Password Reset Code</h2>
  <p style="margin:0 0 18px;color:#cbc4c1;font-size:14.5px;line-height:1.5;">Hi {safe_nick}, enter this 6-digit verification code in ShadowTag to set a new password. This code expires in <strong>10 minutes</strong>.</p>
  <div style="background:#141111;border:1px solid rgba(255,46,35,0.45);border-radius:12px;padding:16px;text-align:center;font-family:ui-monospace,SFMono-Regular,Menlo,monospace;font-size:32px;font-weight:900;letter-spacing:8px;color:#ffffff;">{safe_otp}</div>
  <p style="margin:18px 0 0;color:#8e8684;font-size:12.5px;line-height:1.5;">If you didn't request this reset, you can safely ignore this email.</p>
</div>"#
    )
}

async fn post_json(
    url: &str,
    extra_headers: &[(&str, &str)],
    payload: serde_json::Value,
) -> std::result::Result<(u16, String), String> {
    let headers = Headers::new();
    headers
        .set("Content-Type", "application/json")
        .map_err(|e| format!("header error: {e}"))?;
    for (k, v) in extra_headers {
        headers
            .set(k, v)
            .map_err(|e| format!("header error ({k}): {e}"))?;
    }

    let body_str = payload.to_string();
    let mut init = RequestInit::new();
    init.with_method(Method::Post)
        .with_headers(headers)
        .with_redirect(RequestRedirect::Follow)
        .with_body(Some(worker::wasm_bindgen::JsValue::from_str(&body_str)));

    let req = Request::new_with_init(url, &init).map_err(|e| format!("request init failed: {e}"))?;
    let mut resp = Fetch::Request(req)
        .send()
        .await
        .map_err(|e| format!("fetch failed: {e}"))?;
    let status = resp.status_code();
    let text = resp.text().await.unwrap_or_default();
    Ok((status, text))
}

pub async fn send_otp_email(
    env: &Env,
    to_email: &str,
    nickname: &str,
    otp: &str,
) -> std::result::Result<(), String> {
    let subject = "Your ShadowTag verification code".to_string();
    let text = format!(
        "Your ShadowTag password reset code is: {otp}\n\nThis code expires in 10 minutes. If you didn't request a reset, ignore this email."
    );
    let html = render_otp_html(nickname, otp);

    if let Some(webhook_url) = get_secret_or_var(env, "EMAIL_WEBHOOK_URL") {
        let lower = webhook_url.to_ascii_lowercase();
        if !lower.starts_with("https://script.google.com/") {
            console_error!("Email webhook URL rejected (must be https://script.google.com/)");
            return Err("Invalid EMAIL_WEBHOOK_URL host".into());
        }
        let Some(webhook_secret) = get_secret_or_var(env, "EMAIL_WEBHOOK_SECRET") else {
            console_error!("EMAIL_WEBHOOK_SECRET is not configured");
            return Err("EMAIL_WEBHOOK_SECRET missing".into());
        };
        let (status, body) = post_json(
            &webhook_url,
            &[],
            serde_json::json!({
                "secret": webhook_secret,
                "to": to_email,
                "subject": subject,
                "text": text,
                "html": html,
            }),
        )
        .await?;

        if status >= 400 {
            console_error!("Email webhook failed: HTTP {status}");
            return Err(format!("Email webhook HTTP {status}"));
        }
        let Ok(parsed) = serde_json::from_str::<serde_json::Value>(&body) else {
            console_error!("Email webhook returned non-JSON response");
            return Err("Email webhook returned invalid response".into());
        };
        if parsed.get("ok").and_then(|v| v.as_bool()) != Some(true) {
            let err = parsed
                .get("error")
                .and_then(|v| v.as_str())
                .unwrap_or("webhook rejected");
            console_error!("Email webhook error: {err}");
            return Err(format!("Email webhook error: {err}"));
        }
        return Ok(());
    }

    if let Some(brevo_key) = get_secret_or_var(env, "BREVO_API_KEY") {
        let from_email = get_secret_or_var(env, "EMAIL_FROM")
            .ok_or_else(|| "EMAIL_FROM is required when using BREVO_API_KEY".to_string())?;
        let from_name =
            get_secret_or_var(env, "EMAIL_FROM_NAME").unwrap_or_else(|| "ShadowTag".to_string());
        let (status, body) = post_json(
            "https://api.brevo.com/v3/smtp/email",
            &[("api-key", brevo_key.as_str()), ("accept", "application/json")],
            serde_json::json!({
                "sender": { "name": from_name, "email": from_email },
                "to": [{ "email": to_email, "name": nickname }],
                "subject": subject,
                "textContent": text,
                "htmlContent": html,
            }),
        )
        .await?;
        if status < 200 || status >= 300 {
            console_error!("Brevo API failed: HTTP {status} body={body}");
            return Err(format!("Brevo HTTP {status}"));
        }
        return Ok(());
    }

    if let Some(resend_key) = get_secret_or_var(env, "RESEND_API_KEY") {
        let from_email = get_secret_or_var(env, "EMAIL_FROM")
            .unwrap_or_else(|| "ShadowTag <onboarding@resend.dev>".to_string());
        let auth_header = format!("Bearer {resend_key}");
        let (status, body) = post_json(
            "https://api.resend.com/emails",
            &[("Authorization", auth_header.as_str())],
            serde_json::json!({
                "from": from_email,
                "to": [to_email],
                "subject": subject,
                "text": text,
                "html": html,
            }),
        )
        .await?;
        if status < 200 || status >= 300 {
            console_error!("Resend API failed: HTTP {status} body={body}");
            return Err(format!("Resend HTTP {status}"));
        }
        return Ok(());
    }

    Err("Email provider is not configured".to_string())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn escapes_html_and_renders_otp() {
        let html = render_otp_html("<Shadow&Hero>", "482910");
        assert!(html.contains("&lt;Shadow&amp;Hero&gt;"));
        assert!(html.contains("482910"));
    }
}
