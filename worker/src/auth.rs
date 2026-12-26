use crate::email_otp;
use hmac::Hmac;
use pbkdf2::pbkdf2;
use serde::{Deserialize, Serialize};
use sha2::Sha256;
use subtle::ConstantTimeEq;
use uuid::Uuid;
use worker::{wasm_bindgen::JsValue, D1Database, Date, Env, Headers, Request, Response, Result};

const PBKDF2_ITERATIONS: u32 = 100_000;
const SESSION_TTL_MS: i64 = 30 * 24 * 60 * 60 * 1000;
const OTP_TTL_MS: i64 = 10 * 60 * 1000;
const OTP_COOLDOWN_MS: i64 = 60 * 1000;
const OTP_MAX_ATTEMPTS: i64 = 5;
const RECOVERY_ALPHABET: &[u8] = b"ABCDEFGHJKLMNPQRSTUVWXYZ23456789";

#[derive(Debug, Deserialize)]
struct UserRow {
    id: String,
    email: String,
    nickname: String,
    password_hash: String,
    password_salt: String,
}

#[derive(Debug, Deserialize)]
struct SessionUserRow {
    token: String,
    expires_at: i64,
    id: String,
    email: String,
    nickname: String,
    password_hash: String,
    password_salt: String,
}

#[derive(Debug, Deserialize)]
struct IdRow {
    #[allow(dead_code)]
    id: String,
}

#[derive(Debug, Deserialize)]
struct RecoveryRow {
    code_hash: String,
    code_salt: String,
}

#[derive(Debug, Deserialize)]
struct OtpRow {
    otp_hash: String,
    otp_salt: String,
    expires_at: i64,
    attempts: i64,
    last_sent_at: i64,
}

#[derive(Debug, Deserialize)]
struct StatsRow {
    matches_played: i64,
    wins: i64,
    best_survival_seconds: i64,
    total_distance_meters: f64,
    total_calories: f64,
    fitness_unlocked: i64,
    fitness_enabled: i64,
}

#[derive(Debug, Serialize)]
#[serde(rename_all = "camelCase")]
struct StatsOut {
    matches_played: i64,
    wins: i64,
    best_survival_seconds: i64,
    total_distance_meters: f64,
    total_calories: f64,
    fitness_unlocked: bool,
    fitness_enabled: bool,
}

fn format_stats(row: Option<StatsRow>) -> StatsOut {
    match row {
        Some(r) => StatsOut {
            matches_played: r.matches_played,
            wins: r.wins,
            best_survival_seconds: r.best_survival_seconds,
            total_distance_meters: r.total_distance_meters,
            total_calories: r.total_calories,
            fitness_unlocked: r.fitness_unlocked != 0,
            fitness_enabled: r.fitness_enabled != 0,
        },
        None => StatsOut {
            matches_played: 0,
            wins: 0,
            best_survival_seconds: 0,
            total_distance_meters: 0.0,
            total_calories: 0.0,
            fitness_unlocked: false,
            fitness_enabled: false,
        },
    }
}

fn now_ms() -> i64 {
    Date::now().as_millis() as i64
}

fn random_bytes<const N: usize>() -> [u8; N] {
    let mut buf = [0u8; N];
    let _ = getrandom::getrandom(&mut buf);
    buf
}

fn hash_password(password: &str, salt_hex: Option<&str>) -> (String, String) {
    let salt_bytes: Vec<u8> = match salt_hex {
        Some(s) => hex::decode(s).unwrap_or_else(|_| random_bytes::<16>().to_vec()),
        None => random_bytes::<16>().to_vec(),
    };
    let final_salt_hex = hex::encode(&salt_bytes);
    let mut derived = [0u8; 32];
    pbkdf2::<Hmac<Sha256>>(
        password.as_bytes(),
        &salt_bytes,
        PBKDF2_ITERATIONS,
        &mut derived,
    )
    .expect("PBKDF2 derivation failed");
    (hex::encode(derived), final_salt_hex)
}

fn verify_password(password: &str, stored_hash: &str, stored_salt: &str) -> bool {
    let (computed, _) = hash_password(password, Some(stored_salt));
    if computed.len() != stored_hash.len() {
        return false;
    }
    computed.as_bytes().ct_eq(stored_hash.as_bytes()).into()
}

fn generate_token() -> String {
    hex::encode(random_bytes::<32>())
}

fn generate_recovery_code() -> String {
    let bytes = random_bytes::<8>();
    let chars: String = bytes
        .iter()
        .map(|b| RECOVERY_ALPHABET[(*b as usize) % RECOVERY_ALPHABET.len()] as char)
        .collect();
    format!("{}-{}", &chars[..4], &chars[4..8])
}

fn normalize_recovery_code(raw: &str) -> String {
    raw.trim()
        .to_uppercase()
        .chars()
        .filter(|c| c.is_ascii_alphanumeric())
        .collect()
}

fn generate_otp_code() -> String {
    loop {
        let val = u32::from_le_bytes(random_bytes::<4>());
        // Reject values >= 4_294_000_000 so `val % 1_000_000` is strictly uniform.
        if val < 4_294_000_000 {
            return format!("{:06}", val % 1_000_000);
        }
    }
}

fn normalize_otp(raw: &str) -> String {
    raw.trim()
        .chars()
        .filter(|c| c.is_ascii_digit())
        .collect()
}

fn is_valid_email(email: &str) -> bool {
    if email.is_empty() || email.len() > 254 || email.chars().any(|c| c.is_whitespace()) {
        return false;
    }
    let Some((local, domain)) = email.split_once('@') else {
        return false;
    };
    !local.is_empty()
        && !domain.is_empty()
        && !domain.contains('@')
        && domain.contains('.')
        && !domain.starts_with('.')
        && !domain.ends_with('.')
}

fn cors_headers() -> Headers {
    let headers = Headers::new();
    let _ = headers.set("Access-Control-Allow-Origin", "*");
    let _ = headers.set("Access-Control-Allow-Methods", "GET, POST, PUT, DELETE, OPTIONS");
    let _ = headers.set("Access-Control-Allow-Headers", "Content-Type, Authorization");
    headers
}

fn json_resp<T: Serialize>(body: &T, status: u16) -> Result<Response> {
    let resp = Response::from_json(body)?.with_status(status);
    Ok(resp.with_headers(cors_headers()))
}

fn err_resp(msg: &str, status: u16) -> Result<Response> {
    json_resp(&serde_json::json!({ "error": msg }), status)
}

async fn ensure_recovery_table(db: &D1Database) -> Result<()> {
    db.prepare(
        "CREATE TABLE IF NOT EXISTS recovery_codes (
            user_id TEXT PRIMARY KEY,
            code_hash TEXT NOT NULL,
            code_salt TEXT NOT NULL,
            updated_at INTEGER NOT NULL,
            FOREIGN KEY (user_id) REFERENCES users(id) ON DELETE CASCADE
        )",
    )
    .run()
    .await?;
    Ok(())
}

async fn ensure_otp_table(db: &D1Database) -> Result<()> {
    db.prepare(
        "CREATE TABLE IF NOT EXISTS password_reset_otps (
            email TEXT PRIMARY KEY,
            otp_hash TEXT NOT NULL,
            otp_salt TEXT NOT NULL,
            expires_at INTEGER NOT NULL,
            attempts INTEGER NOT NULL DEFAULT 0,
            last_sent_at INTEGER NOT NULL
        )",
    )
    .run()
    .await?;
    Ok(())
}

async fn get_authenticated_user(
    req: &Request,
    db: &D1Database,
) -> Result<Option<(UserRow, String)>> {
    let auth = req.headers().get("Authorization")?.unwrap_or_default();
    let Some(token) = auth.strip_prefix("Bearer ").map(str::trim) else {
        return Ok(None);
    };
    if token.is_empty() {
        return Ok(None);
    }

    let session = db
        .prepare(
            "SELECT s.token, s.expires_at, u.id, u.email, u.nickname, u.password_hash, u.password_salt
             FROM sessions s JOIN users u ON u.id = s.user_id WHERE s.token = ?",
        )
        .bind(&[JsValue::from_str(token)])?
        .first::<SessionUserRow>(None)
        .await?;

    let Some(row) = session else {
        return Ok(None);
    };

    if row.expires_at < now_ms() {
        let _ = db
            .prepare("DELETE FROM sessions WHERE token = ?")
            .bind(&[JsValue::from_str(token)])?
            .run()
            .await;
        return Ok(None);
    }

    Ok(Some((
        UserRow {
            id: row.id,
            email: row.email,
            nickname: row.nickname,
            password_hash: row.password_hash,
            password_salt: row.password_salt,
        },
        row.token,
    )))
}

#[derive(Deserialize)]
struct SignupBody {
    email: Option<String>,
    password: Option<String>,
    nickname: Option<String>,
}

#[derive(Deserialize)]
struct LoginBody {
    email: Option<String>,
    password: Option<String>,
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct ResetPasswordBody {
    email: Option<String>,
    recovery_code: Option<String>,
    new_password: Option<String>,
}

#[derive(Deserialize)]
struct ForgotPasswordBody {
    email: Option<String>,
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct ResetWithOtpBody {
    email: Option<String>,
    otp: Option<String>,
    new_password: Option<String>,
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct ChangePasswordBody {
    current_password: Option<String>,
    new_password: Option<String>,
}

pub async fn handle_auth_request(req: &mut Request, env: &Env) -> Result<Option<Response>> {
    let url = req.url()?;
    let path = url.path().to_string();
    let method = req.method();

    if method == worker::Method::Options && (path.starts_with("/auth/") || path.starts_with("/profile")) {
        return Ok(Some(Response::empty()?.with_status(204).with_headers(cors_headers())));
    }

    if path == "/auth/signup" && method == worker::Method::Post {
        let Ok(body) = req.json::<SignupBody>().await else {
            return Ok(Some(err_resp("Invalid JSON", 400)?));
        };
        let email = body.email.unwrap_or_default().trim().to_lowercase();
        let password = body.password.unwrap_or_default();
        let nick_raw = body.nickname.unwrap_or_default().trim().to_string();
        let nickname: String = if nick_raw.is_empty() {
            "Shadow".into()
        } else {
            nick_raw.chars().take(20).collect()
        };

        if !is_valid_email(&email) {
            return Ok(Some(err_resp("Enter a valid email address.", 400)?));
        }
        if password.len() < 6 || password.len() > 128 {
            return Ok(Some(err_resp(
                "Password must be between 6 and 128 characters.",
                400,
            )?));
        }

        let db = env.d1("DB")?;
        let existing = db
            .prepare("SELECT id FROM users WHERE email = ?")
            .bind(&[JsValue::from_str(&email)])?
            .first::<IdRow>(None)
            .await?;
        if existing.is_some() {
            return Ok(Some(err_resp("Email already registered.", 409)?));
        }

        let user_id = Uuid::new_v4().to_string();
        let now = now_ms();
        let (hash_hex, salt_hex) = hash_password(&password, None);
        let token = generate_token();
        let recovery_code = generate_recovery_code();
        let (rec_hash, rec_salt) = hash_password(&normalize_recovery_code(&recovery_code), None);

        ensure_recovery_table(&db).await?;
        let batch_res = db
            .batch(vec![
                db.prepare(
                    "INSERT INTO users (id, email, nickname, password_hash, password_salt, created_at) VALUES (?, ?, ?, ?, ?, ?)",
                )
                .bind(&[
                    JsValue::from_str(&user_id),
                    JsValue::from_str(&email),
                    JsValue::from_str(&nickname),
                    JsValue::from_str(&hash_hex),
                    JsValue::from_str(&salt_hex),
                    JsValue::from_f64(now as f64),
                ])?,
                db.prepare("INSERT INTO user_stats (user_id, updated_at) VALUES (?, ?)")
                    .bind(&[JsValue::from_str(&user_id), JsValue::from_f64(now as f64)])?,
                db.prepare(
                    "INSERT INTO recovery_codes (user_id, code_hash, code_salt, updated_at) VALUES (?, ?, ?, ?)",
                )
                .bind(&[
                    JsValue::from_str(&user_id),
                    JsValue::from_str(&rec_hash),
                    JsValue::from_str(&rec_salt),
                    JsValue::from_f64(now as f64),
                ])?,
                db.prepare(
                    "INSERT INTO sessions (token, user_id, created_at, expires_at) VALUES (?, ?, ?, ?)",
                )
                .bind(&[
                    JsValue::from_str(&token),
                    JsValue::from_str(&user_id),
                    JsValue::from_f64(now as f64),
                    JsValue::from_f64((now + SESSION_TTL_MS) as f64),
                ])?,
            ])
            .await;

        if let Err(err) = batch_res {
            if err.to_string().contains("UNIQUE constraint failed") {
                return Ok(Some(err_resp("Email already registered.", 409)?));
            }
            return Err(err);
        }

        return Ok(Some(json_resp(
            &serde_json::json!({
                "token": token,
                "recoveryCode": recovery_code,
                "user": { "id": user_id, "email": email, "nickname": nickname },
                "stats": format_stats(None),
            }),
            201,
        )?));
    }

    if path == "/auth/login" && method == worker::Method::Post {
        let Ok(body) = req.json::<LoginBody>().await else {
            return Ok(Some(err_resp("Invalid JSON", 400)?));
        };
        let email = body.email.unwrap_or_default().trim().to_lowercase();
        let password = body.password.unwrap_or_default();
        if email.is_empty() || password.is_empty() || password.len() > 128 {
            return Ok(Some(err_resp("Invalid email or password.", 401)?));
        }

        let db = env.d1("DB")?;
        let user = db
            .prepare("SELECT id, email, nickname, password_hash, password_salt FROM users WHERE email = ?")
            .bind(&[JsValue::from_str(&email)])?
            .first::<UserRow>(None)
            .await?;

        let Some(user) = user else {
            return Ok(Some(err_resp("Invalid email or password.", 401)?));
        };
        if !verify_password(&password, &user.password_hash, &user.password_salt) {
            return Ok(Some(err_resp("Invalid email or password.", 401)?));
        }

        let token = generate_token();
        let now = now_ms();
        db.prepare(
            "INSERT INTO sessions (token, user_id, created_at, expires_at) VALUES (?, ?, ?, ?)",
        )
        .bind(&[
            JsValue::from_str(&token),
            JsValue::from_str(&user.id),
            JsValue::from_f64(now as f64),
            JsValue::from_f64((now + SESSION_TTL_MS) as f64),
        ])?
        .run()
        .await?;

        let stats_row = db
            .prepare("SELECT * FROM user_stats WHERE user_id = ?")
            .bind(&[JsValue::from_str(&user.id)])?
            .first::<StatsRow>(None)
            .await?;

        return Ok(Some(json_resp(
            &serde_json::json!({
                "token": token,
                "user": { "id": user.id, "email": user.email, "nickname": user.nickname },
                "stats": format_stats(stats_row),
            }),
            200,
        )?));
    }

    if path == "/auth/recovery-code" && method == worker::Method::Post {
        let db = env.d1("DB")?;
        let Some((user, _)) = get_authenticated_user(req, &db).await? else {
            return Ok(Some(err_resp("Unauthorized", 401)?));
        };

        ensure_recovery_table(&db).await?;
        let recovery_code = generate_recovery_code();
        let (rec_hash, rec_salt) = hash_password(&normalize_recovery_code(&recovery_code), None);
        let now = now_ms();

        db.prepare(
            "INSERT INTO recovery_codes (user_id, code_hash, code_salt, updated_at)
             VALUES (?, ?, ?, ?)
             ON CONFLICT(user_id) DO UPDATE SET
               code_hash = excluded.code_hash,
               code_salt = excluded.code_salt,
               updated_at = excluded.updated_at",
        )
        .bind(&[
            JsValue::from_str(&user.id),
            JsValue::from_str(&rec_hash),
            JsValue::from_str(&rec_salt),
            JsValue::from_f64(now as f64),
        ])?
        .run()
        .await?;

        return Ok(Some(json_resp(
            &serde_json::json!({ "recoveryCode": recovery_code }),
            200,
        )?));
    }

    if path == "/auth/reset-password" && method == worker::Method::Post {
        let Ok(body) = req.json::<ResetPasswordBody>().await else {
            return Ok(Some(err_resp("Invalid JSON", 400)?));
        };
        let email = body.email.unwrap_or_default().trim().to_lowercase();
        let normalized_code = normalize_recovery_code(&body.recovery_code.unwrap_or_default());
        let new_password = body.new_password.unwrap_or_default();

        if !is_valid_email(&email) {
            return Ok(Some(err_resp("Enter a valid email address.", 400)?));
        }
        if normalized_code.len() != 8 {
            return Ok(Some(err_resp(
                "Enter your 8-character recovery key (XXXX-XXXX).",
                400,
            )?));
        }
        if new_password.len() < 6 || new_password.len() > 128 {
            return Ok(Some(err_resp(
                "New password must be between 6 and 128 characters.",
                400,
            )?));
        }

        let db = env.d1("DB")?;
        ensure_recovery_table(&db).await?;
        let user = db
            .prepare("SELECT id, email, nickname, password_hash, password_salt FROM users WHERE email = ?")
            .bind(&[JsValue::from_str(&email)])?
            .first::<UserRow>(None)
            .await?;

        let Some(user) = user else {
            return Ok(Some(err_resp("Invalid email or recovery key.", 401)?));
        };

        let rec_row = db
            .prepare("SELECT code_hash, code_salt FROM recovery_codes WHERE user_id = ?")
            .bind(&[JsValue::from_str(&user.id)])?
            .first::<RecoveryRow>(None)
            .await?;

        let Some(rec_row) = rec_row else {
            return Ok(Some(err_resp("Invalid email or recovery key.", 401)?));
        };
        if !verify_password(&normalized_code, &rec_row.code_hash, &rec_row.code_salt) {
            return Ok(Some(err_resp("Invalid email or recovery key.", 401)?));
        }

        let now = now_ms();
        let (next_hash, next_salt) = hash_password(&new_password, None);
        let next_recovery_code = generate_recovery_code();
        let (next_rec_hash, next_rec_salt) =
            hash_password(&normalize_recovery_code(&next_recovery_code), None);
        let token = generate_token();

        let results = db
            .batch(vec![
                db.prepare(
                    "UPDATE recovery_codes SET code_hash = ?, code_salt = ?, updated_at = ? WHERE user_id = ? AND code_hash = ?",
                )
                .bind(&[
                    JsValue::from_str(&next_rec_hash),
                    JsValue::from_str(&next_rec_salt),
                    JsValue::from_f64(now as f64),
                    JsValue::from_str(&user.id),
                    JsValue::from_str(&rec_row.code_hash),
                ])?,
                db.prepare("UPDATE users SET password_hash = ?, password_salt = ? WHERE id = ?")
                    .bind(&[
                        JsValue::from_str(&next_hash),
                        JsValue::from_str(&next_salt),
                        JsValue::from_str(&user.id),
                    ])?,
                db.prepare("DELETE FROM sessions WHERE user_id = ?")
                    .bind(&[JsValue::from_str(&user.id)])?,
                db.prepare(
                    "INSERT INTO sessions (token, user_id, created_at, expires_at) VALUES (?, ?, ?, ?)",
                )
                .bind(&[
                    JsValue::from_str(&token),
                    JsValue::from_str(&user.id),
                    JsValue::from_f64(now as f64),
                    JsValue::from_f64((now + SESSION_TTL_MS) as f64),
                ])?,
            ])
            .await?;

        let changed = results
            .first()
            .and_then(|r| r.meta().ok().flatten())
            .and_then(|m| m.changes)
            .unwrap_or(0);
        if changed == 0 {
            return Ok(Some(err_resp("Invalid email or recovery key.", 401)?));
        }

        let stats_row = db
            .prepare("SELECT * FROM user_stats WHERE user_id = ?")
            .bind(&[JsValue::from_str(&user.id)])?
            .first::<StatsRow>(None)
            .await?;

        return Ok(Some(json_resp(
            &serde_json::json!({
                "token": token,
                "recoveryCode": next_recovery_code,
                "user": { "id": user.id, "email": user.email, "nickname": user.nickname },
                "stats": format_stats(stats_row),
            }),
            200,
        )?));
    }

    if path == "/auth/forgot-password" && method == worker::Method::Post {
        let Ok(body) = req.json::<ForgotPasswordBody>().await else {
            return Ok(Some(err_resp("Invalid JSON", 400)?));
        };
        let email = body.email.unwrap_or_default().trim().to_lowercase();
        if !is_valid_email(&email) {
            return Ok(Some(err_resp("Enter a valid email address.", 400)?));
        }
        if !email_otp::is_email_configured(env) {
            return Ok(Some(err_resp(
                "Email OTP is not configured on the server yet. Use your Recovery Key or set up the email sender.",
                503,
            )?));
        }

        let db = env.d1("DB")?;
        ensure_otp_table(&db).await?;
        let user = db
            .prepare("SELECT id, email, nickname, password_hash, password_salt FROM users WHERE email = ?")
            .bind(&[JsValue::from_str(&email)])?
            .first::<UserRow>(None)
            .await?;

        let Some(user) = user else {
            return Ok(Some(err_resp("No account found with that email.", 404)?));
        };

        let now = now_ms();
        let existing_otp = db
            .prepare("SELECT otp_hash, otp_salt, expires_at, attempts, last_sent_at FROM password_reset_otps WHERE email = ?")
            .bind(&[JsValue::from_str(&email)])?
            .first::<OtpRow>(None)
            .await?;

        if let Some(prev) = existing_otp {
            let elapsed = now - prev.last_sent_at;
            if elapsed < OTP_COOLDOWN_MS && elapsed >= 0 {
                let wait_sec = ((OTP_COOLDOWN_MS - elapsed) + 999) / 1000;
                return Ok(Some(err_resp(
                    &format!("Please wait {wait_sec}s before requesting a new code."),
                    429,
                )?));
            }
        }

        let otp = generate_otp_code();
        let (otp_hash, otp_salt) = hash_password(&format!("{email}:{otp}"), None);
        let expires_at = now + OTP_TTL_MS;

        db.prepare(
            "INSERT INTO password_reset_otps (email, otp_hash, otp_salt, expires_at, attempts, last_sent_at)
             VALUES (?, ?, ?, ?, 0, ?)
             ON CONFLICT(email) DO UPDATE SET
               otp_hash = excluded.otp_hash,
               otp_salt = excluded.otp_salt,
               expires_at = excluded.expires_at,
               attempts = 0,
               last_sent_at = excluded.last_sent_at",
        )
        .bind(&[
            JsValue::from_str(&email),
            JsValue::from_str(&otp_hash),
            JsValue::from_str(&otp_salt),
            JsValue::from_f64(expires_at as f64),
            JsValue::from_f64(now as f64),
        ])?
        .run()
        .await?;

        if let Err(_reason) = email_otp::send_otp_email(env, &email, &user.nickname, &otp).await {
            let _ = db
                .prepare("DELETE FROM password_reset_otps WHERE email = ?")
                .bind(&[JsValue::from_str(&email)])?
                .run()
                .await;
            return Ok(Some(err_resp(
                "Could not deliver the verification email right now. Try again shortly.",
                502,
            )?));
        }

        return Ok(Some(json_resp(
            &serde_json::json!({
                "ok": true,
                "expiresInSeconds": OTP_TTL_MS / 1000,
            }),
            200,
        )?));
    }

    if path == "/auth/reset-with-otp" && method == worker::Method::Post {
        let Ok(body) = req.json::<ResetWithOtpBody>().await else {
            return Ok(Some(err_resp("Invalid JSON", 400)?));
        };
        let email = body.email.unwrap_or_default().trim().to_lowercase();
        let otp = normalize_otp(&body.otp.unwrap_or_default());
        let new_password = body.new_password.unwrap_or_default();

        if !is_valid_email(&email) {
            return Ok(Some(err_resp("Enter a valid email address.", 400)?));
        }
        if otp.len() != 6 {
            return Ok(Some(err_resp(
                "Enter the 6-digit verification code from your email.",
                400,
            )?));
        }
        if new_password.len() < 6 || new_password.len() > 128 {
            return Ok(Some(err_resp(
                "New password must be between 6 and 128 characters.",
                400,
            )?));
        }

        let db = env.d1("DB")?;
        ensure_otp_table(&db).await?;
        ensure_recovery_table(&db).await?;

        let user = db
            .prepare("SELECT id, email, nickname, password_hash, password_salt FROM users WHERE email = ?")
            .bind(&[JsValue::from_str(&email)])?
            .first::<UserRow>(None)
            .await?;

        let Some(user) = user else {
            return Ok(Some(err_resp("Invalid email or verification code.", 401)?));
        };

        let otp_row = db
            .prepare("SELECT otp_hash, otp_salt, expires_at, attempts, last_sent_at FROM password_reset_otps WHERE email = ?")
            .bind(&[JsValue::from_str(&email)])?
            .first::<OtpRow>(None)
            .await?;

        let Some(otp_row) = otp_row else {
            return Ok(Some(err_resp(
                "No active verification code. Tap Send Code first.",
                401,
            )?));
        };

        let now = now_ms();
        if now > otp_row.expires_at {
            let _ = db
                .prepare("DELETE FROM password_reset_otps WHERE email = ?")
                .bind(&[JsValue::from_str(&email)])?
                .run()
                .await;
            return Ok(Some(err_resp(
                "Verification code expired. Request a new code.",
                401,
            )?));
        }

        if otp_row.attempts >= OTP_MAX_ATTEMPTS {
            let _ = db
                .prepare("DELETE FROM password_reset_otps WHERE email = ?")
                .bind(&[JsValue::from_str(&email)])?
                .run()
                .await;
            return Ok(Some(err_resp(
                "Too many wrong attempts. Request a new verification code.",
                429,
            )?));
        }

        if !verify_password(&format!("{email}:{otp}"), &otp_row.otp_hash, &otp_row.otp_salt) {
            let next_attempts = otp_row.attempts + 1;
            if next_attempts >= OTP_MAX_ATTEMPTS {
                let _ = db
                    .prepare("DELETE FROM password_reset_otps WHERE email = ?")
                    .bind(&[JsValue::from_str(&email)])?
                    .run()
                    .await;
                return Ok(Some(err_resp(
                    "Too many wrong attempts. Request a new verification code.",
                    429,
                )?));
            }
            let _ = db
                .prepare("UPDATE password_reset_otps SET attempts = ? WHERE email = ?")
                .bind(&[
                    JsValue::from_f64(next_attempts as f64),
                    JsValue::from_str(&email),
                ])?
                .run()
                .await;
            let left = OTP_MAX_ATTEMPTS - next_attempts;
            return Ok(Some(err_resp(
                &format!("Invalid verification code. {left} attempt(s) left."),
                401,
            )?));
        }

        let (next_hash, next_salt) = hash_password(&new_password, None);
        let next_recovery_code = generate_recovery_code();
        let (next_rec_hash, next_rec_salt) =
            hash_password(&normalize_recovery_code(&next_recovery_code), None);
        let token = generate_token();

        let results = db
            .batch(vec![
                db.prepare("DELETE FROM password_reset_otps WHERE email = ? AND otp_hash = ?")
                    .bind(&[
                        JsValue::from_str(&email),
                        JsValue::from_str(&otp_row.otp_hash),
                    ])?,
                db.prepare("UPDATE users SET password_hash = ?, password_salt = ? WHERE id = ?")
                    .bind(&[
                        JsValue::from_str(&next_hash),
                        JsValue::from_str(&next_salt),
                        JsValue::from_str(&user.id),
                    ])?,
                db.prepare(
                    "INSERT INTO recovery_codes (user_id, code_hash, code_salt, updated_at)
                     VALUES (?, ?, ?, ?)
                     ON CONFLICT(user_id) DO UPDATE SET
                       code_hash = excluded.code_hash,
                       code_salt = excluded.code_salt,
                       updated_at = excluded.updated_at",
                )
                .bind(&[
                    JsValue::from_str(&user.id),
                    JsValue::from_str(&next_rec_hash),
                    JsValue::from_str(&next_rec_salt),
                    JsValue::from_f64(now as f64),
                ])?,
                db.prepare("DELETE FROM sessions WHERE user_id = ?")
                    .bind(&[JsValue::from_str(&user.id)])?,
                db.prepare(
                    "INSERT INTO sessions (token, user_id, created_at, expires_at) VALUES (?, ?, ?, ?)",
                )
                .bind(&[
                    JsValue::from_str(&token),
                    JsValue::from_str(&user.id),
                    JsValue::from_f64(now as f64),
                    JsValue::from_f64((now + SESSION_TTL_MS) as f64),
                ])?,
            ])
            .await?;

        let consumed = results
            .first()
            .and_then(|r| r.meta().ok().flatten())
            .and_then(|m| m.changes)
            .unwrap_or(0);
        if consumed == 0 {
            return Ok(Some(err_resp(
                "Verification code already used. Request a new code.",
                401,
            )?));
        }

        let stats_row = db
            .prepare("SELECT * FROM user_stats WHERE user_id = ?")
            .bind(&[JsValue::from_str(&user.id)])?
            .first::<StatsRow>(None)
            .await?;

        return Ok(Some(json_resp(
            &serde_json::json!({
                "token": token,
                "recoveryCode": next_recovery_code,
                "user": { "id": user.id, "email": user.email, "nickname": user.nickname },
                "stats": format_stats(stats_row),
            }),
            200,
        )?));
    }

    if path == "/auth/change-password" && method == worker::Method::Post {
        let db = env.d1("DB")?;
        let Some((user, _)) = get_authenticated_user(req, &db).await? else {
            return Ok(Some(err_resp("Unauthorized", 401)?));
        };
        let Ok(body) = req.json::<ChangePasswordBody>().await else {
            return Ok(Some(err_resp("Invalid JSON", 400)?));
        };
        let current_password = body.current_password.unwrap_or_default();
        let new_password = body.new_password.unwrap_or_default();
        if current_password.is_empty() || current_password.len() > 128 {
            return Ok(Some(err_resp("Enter your current password.", 400)?));
        }
        if new_password.len() < 6 || new_password.len() > 128 {
            return Ok(Some(err_resp(
                "New password must be between 6 and 128 characters.",
                400,
            )?));
        }
        if !verify_password(&current_password, &user.password_hash, &user.password_salt) {
            return Ok(Some(err_resp("Current password is incorrect.", 401)?));
        }

        ensure_recovery_table(&db).await?;
        let now = now_ms();
        let (next_hash, next_salt) = hash_password(&new_password, None);
        let next_recovery_code = generate_recovery_code();
        let (next_rec_hash, next_rec_salt) =
            hash_password(&normalize_recovery_code(&next_recovery_code), None);
        let token = generate_token();

        db.batch(vec![
            db.prepare("UPDATE users SET password_hash = ?, password_salt = ? WHERE id = ?")
                .bind(&[
                    JsValue::from_str(&next_hash),
                    JsValue::from_str(&next_salt),
                    JsValue::from_str(&user.id),
                ])?,
            db.prepare(
                "INSERT INTO recovery_codes (user_id, code_hash, code_salt, updated_at)
                 VALUES (?, ?, ?, ?)
                 ON CONFLICT(user_id) DO UPDATE SET
                   code_hash = excluded.code_hash,
                   code_salt = excluded.code_salt,
                   updated_at = excluded.updated_at",
            )
            .bind(&[
                JsValue::from_str(&user.id),
                JsValue::from_str(&next_rec_hash),
                JsValue::from_str(&next_rec_salt),
                JsValue::from_f64(now as f64),
            ])?,
            db.prepare("DELETE FROM sessions WHERE user_id = ?")
                .bind(&[JsValue::from_str(&user.id)])?,
            db.prepare(
                "INSERT INTO sessions (token, user_id, created_at, expires_at) VALUES (?, ?, ?, ?)",
            )
            .bind(&[
                JsValue::from_str(&token),
                JsValue::from_str(&user.id),
                JsValue::from_f64(now as f64),
                JsValue::from_f64((now + SESSION_TTL_MS) as f64),
            ])?,
        ])
        .await?;

        let stats_row = db
            .prepare("SELECT * FROM user_stats WHERE user_id = ?")
            .bind(&[JsValue::from_str(&user.id)])?
            .first::<StatsRow>(None)
            .await?;

        return Ok(Some(json_resp(
            &serde_json::json!({
                "token": token,
                "recoveryCode": next_recovery_code,
                "user": { "id": user.id, "email": user.email, "nickname": user.nickname },
                "stats": format_stats(stats_row),
            }),
            200,
        )?));
    }

    if path == "/auth/logout" && method == worker::Method::Post {
        let db = env.d1("DB")?;
        if let Some((_, token)) = get_authenticated_user(req, &db).await? {
            let _ = db
                .prepare("DELETE FROM sessions WHERE token = ?")
                .bind(&[JsValue::from_str(&token)])?
                .run()
                .await;
        }
        return Ok(Some(json_resp(&serde_json::json!({ "ok": true }), 200)?));
    }

    if path == "/auth/account" && method == worker::Method::Delete {
        let db = env.d1("DB")?;
        let Some((user, _)) = get_authenticated_user(req, &db).await? else {
            return Ok(Some(err_resp("Unauthorized", 401)?));
        };
        ensure_recovery_table(&db).await?;
        db.batch(vec![
            db.prepare("DELETE FROM sessions WHERE user_id = ?")
                .bind(&[JsValue::from_str(&user.id)])?,
            db.prepare("DELETE FROM recovery_codes WHERE user_id = ?")
                .bind(&[JsValue::from_str(&user.id)])?,
            db.prepare("DELETE FROM user_stats WHERE user_id = ?")
                .bind(&[JsValue::from_str(&user.id)])?,
            db.prepare("DELETE FROM users WHERE id = ?")
                .bind(&[JsValue::from_str(&user.id)])?,
        ])
        .await?;
        return Ok(Some(json_resp(&serde_json::json!({ "ok": true }), 200)?));
    }

    if path == "/auth/delete-account" && method == worker::Method::Post {
        let Ok(body) = req.json::<LoginBody>().await else {
            return Ok(Some(err_resp("Invalid JSON", 400)?));
        };
        let email = body.email.unwrap_or_default().trim().to_lowercase();
        let password = body.password.unwrap_or_default();
        if email.is_empty() || password.is_empty() || password.len() > 128 {
            return Ok(Some(err_resp("Invalid email or password.", 401)?));
        }

        let db = env.d1("DB")?;
        let user = db
            .prepare("SELECT id, email, nickname, password_hash, password_salt FROM users WHERE email = ?")
            .bind(&[JsValue::from_str(&email)])?
            .first::<UserRow>(None)
            .await?;

        let Some(user) = user else {
            return Ok(Some(err_resp("Invalid email or password.", 401)?));
        };
        if !verify_password(&password, &user.password_hash, &user.password_salt) {
            return Ok(Some(err_resp("Invalid email or password.", 401)?));
        }

        ensure_recovery_table(&db).await?;
        db.batch(vec![
            db.prepare("DELETE FROM sessions WHERE user_id = ?")
                .bind(&[JsValue::from_str(&user.id)])?,
            db.prepare("DELETE FROM recovery_codes WHERE user_id = ?")
                .bind(&[JsValue::from_str(&user.id)])?,
            db.prepare("DELETE FROM user_stats WHERE user_id = ?")
                .bind(&[JsValue::from_str(&user.id)])?,
            db.prepare("DELETE FROM users WHERE id = ?")
                .bind(&[JsValue::from_str(&user.id)])?,
        ])
        .await?;
        return Ok(Some(json_resp(&serde_json::json!({ "ok": true }), 200)?));
    }

    if path == "/profile" && method == worker::Method::Get {
        let db = env.d1("DB")?;
        let Some((user, _)) = get_authenticated_user(req, &db).await? else {
            return Ok(Some(err_resp("Unauthorized", 401)?));
        };

        let stats_row = db
            .prepare("SELECT * FROM user_stats WHERE user_id = ?")
            .bind(&[JsValue::from_str(&user.id)])?
            .first::<StatsRow>(None)
            .await?;

        return Ok(Some(json_resp(
            &serde_json::json!({
                "user": { "id": user.id, "email": user.email, "nickname": user.nickname },
                "stats": format_stats(stats_row),
            }),
            200,
        )?));
    }

    if path == "/profile/sync" && method == worker::Method::Put {
        let db = env.d1("DB")?;
        let Some((user, _)) = get_authenticated_user(req, &db).await? else {
            return Ok(Some(err_resp("Unauthorized", 401)?));
        };

        let Ok(body) = req.json::<serde_json::Value>().await else {
            return Ok(Some(err_resp("Invalid JSON", 400)?));
        };
        let Some(obj) = body.as_object() else {
            return Ok(Some(err_resp("Invalid JSON", 400)?));
        };

        let num_in = |key: &str, max: f64| -> f64 {
            obj.get(key)
                .and_then(|v| v.as_f64())
                .filter(|n| n.is_finite())
                .map(|n| n.clamp(0.0, max))
                .unwrap_or(0.0)
        };

        let in_matches = num_in("matchesPlayed", 1_000_000.0).floor();
        let in_wins = num_in("wins", 1_000_000.0).floor();
        let in_best = num_in("bestSurvivalSeconds", 86_400.0).floor();
        let in_dist = num_in("totalDistanceMeters", 100_000_000.0);
        let in_cal = num_in("totalCalories", 10_000_000.0);
        let in_unlocked = if obj.get("fitnessUnlocked").and_then(|v| v.as_bool()) == Some(true) {
            1.0
        } else {
            0.0
        };
        let has_enabled = obj.get("fitnessEnabled").and_then(|v| v.as_bool()).is_some();
        let in_enabled = if obj.get("fitnessEnabled").and_then(|v| v.as_bool()) == Some(true) {
            1.0
        } else {
            0.0
        };

        let next_nickname: String = obj
            .get("nickname")
            .and_then(|v| v.as_str())
            .map(str::trim)
            .filter(|s| !s.is_empty())
            .map(|s| s.chars().take(20).collect())
            .unwrap_or_else(|| user.nickname.clone());

        let now = now_ms();
        db.batch(vec![
            db.prepare("UPDATE users SET nickname = ? WHERE id = ?")
                .bind(&[JsValue::from_str(&next_nickname), JsValue::from_str(&user.id)])?,
            db.prepare(
                "INSERT INTO user_stats (user_id, matches_played, wins, best_survival_seconds, total_distance_meters, total_calories, fitness_unlocked, fitness_enabled, updated_at)
                 VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)
                 ON CONFLICT(user_id) DO UPDATE SET
                   matches_played = MAX(user_stats.matches_played, excluded.matches_played),
                   wins = MAX(user_stats.wins, excluded.wins),
                   best_survival_seconds = MAX(user_stats.best_survival_seconds, excluded.best_survival_seconds),
                   total_distance_meters = MAX(user_stats.total_distance_meters, excluded.total_distance_meters),
                   total_calories = MAX(user_stats.total_calories, excluded.total_calories),
                   fitness_unlocked = MAX(user_stats.fitness_unlocked, excluded.fitness_unlocked),
                   fitness_enabled = CASE WHEN ? = 1 THEN excluded.fitness_enabled ELSE user_stats.fitness_enabled END,
                   updated_at = excluded.updated_at",
            )
            .bind(&[
                JsValue::from_str(&user.id),
                JsValue::from_f64(in_matches),
                JsValue::from_f64(in_wins),
                JsValue::from_f64(in_best),
                JsValue::from_f64(in_dist),
                JsValue::from_f64(in_cal),
                JsValue::from_f64(in_unlocked),
                JsValue::from_f64(if has_enabled { in_enabled } else { 0.0 }),
                JsValue::from_f64(now as f64),
                JsValue::from_f64(if has_enabled { 1.0 } else { 0.0 }),
            ])?,
        ])
        .await?;

        let updated_row = db
            .prepare("SELECT * FROM user_stats WHERE user_id = ?")
            .bind(&[JsValue::from_str(&user.id)])?
            .first::<StatsRow>(None)
            .await?;

        return Ok(Some(json_resp(
            &serde_json::json!({
                "user": { "id": user.id, "email": user.email, "nickname": next_nickname },
                "stats": format_stats(updated_row),
            }),
            200,
        )?));
    }

    Ok(None)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn normalizes_and_hashes_otp() {
        assert_eq!(normalize_otp(" 12-34 56 "), "123456");
        let (h, s) = hash_password("player@example.com:123456", None);
        assert!(verify_password("player@example.com:123456", &h, &s));
        assert!(!verify_password("player@example.com:654321", &h, &s));
    }

    #[test]
    fn validates_emails_cleanly() {
        assert!(is_valid_email("agent@gmail.com"));
        assert!(!is_valid_email("bad-email"));
        assert!(!is_valid_email("a b@gmail.com"));
    }
}
