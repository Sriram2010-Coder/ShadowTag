mod auth;
mod email_otp;
mod game_room;
mod geo;
mod legal;
mod stealth;
mod types;

use worker::{event, Context, Env, Headers, Method, Request, Response, Result};

pub use game_room::GameRoom;

const SITE_HTML: &str = include_str!("site.html");

fn html_response(method: &Method, html: &str) -> Result<Response> {
    let headers = Headers::new();
    let _ = headers.set("content-type", "text/html; charset=utf-8");
    let _ = headers.set("cache-control", "public, max-age=300");
    let _ = headers.set("x-content-type-options", "nosniff");
    let _ = headers.set("x-frame-options", "DENY");
    let _ = headers.set("referrer-policy", "strict-origin-when-cross-origin");
    let resp = if *method == Method::Head {
        Response::empty()?
    } else {
        Response::ok(html)?
    };
    Ok(resp.with_headers(headers))
}

fn health_cors_headers() -> Headers {
    let headers = Headers::new();
    let _ = headers.set("access-control-allow-origin", "*");
    let _ = headers.set("access-control-allow-methods", "GET, HEAD, OPTIONS");
    let _ = headers.set("access-control-allow-headers", "content-type");
    headers
}

fn parse_room_code(path: &str) -> Option<String> {
    let rest = path.strip_prefix("/room/")?;
    let code = rest.strip_suffix("/ws")?;
    if code.len() == 6 && code.bytes().all(|b| b.is_ascii_alphanumeric()) {
        Some(code.to_ascii_uppercase())
    } else {
        None
    }
}

#[event(fetch)]
async fn fetch(mut req: Request, env: Env, _ctx: Context) -> Result<Response> {
    let url = req.url()?;
    let path = url.path().to_string();
    let method = req.method();

    if matches!(method, Method::Get | Method::Head) && (path == "/" || path == "/index.html") {
        return html_response(&method, SITE_HTML);
    }

    if matches!(method, Method::Get | Method::Head) && path == "/privacy" {
        return html_response(&method, legal::PRIVACY_HTML);
    }

    if matches!(method, Method::Get | Method::Head) && path == "/delete-account" {
        return html_response(&method, legal::DELETE_ACCOUNT_HTML);
    }

    if path == "/health" {
        if method == Method::Options {
            return Ok(Response::empty()?
                .with_status(204)
                .with_headers(health_cors_headers()));
        }
        return Ok(
            Response::from_json(&serde_json::json!({
                "ok": true,
                "service": "shadowtag-worker",
                "runtime": "rust-wasm",
            }))?
            .with_headers(health_cors_headers()),
        );
    }

    if let Some(auth_resp) = auth::handle_auth_request(&mut req, &env).await? {
        return Ok(auth_resp);
    }

    if let Some(code) = parse_room_code(&path) {
        let ns = env.durable_object("GAME_ROOM")?;
        let stub = ns.id_from_name(&code)?.get_stub()?;
        return stub.fetch_with_request(req).await;
    }

    Response::error("Not found", 404)
}
