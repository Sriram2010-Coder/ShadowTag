use std::cell::{Cell, RefCell};
use std::collections::HashMap;
use std::f64::consts::PI;

use uuid::Uuid;
use worker::{
    durable_object, Date, DurableObject, Env, Request, Response, Result, ScheduledTime, State,
    WebSocket, WebSocketIncomingMessage, WebSocketPair,
};

use crate::geo::{
    haversine_distance_meters, is_point_in_polygon, is_valid_lat_lng, is_valid_lat_lng_value,
    normalize_lng, polygon_centroid, scale_polygon,
};
use crate::stealth::build_client_room_view;
use crate::types::{
    ClientMessage, GameMode, HealthDetails, ItemsRemaining, LatLng, MatchConfig, MatchConfigPatch,
    MatchState, PingSnapshot, PlayerAttachment, PlayerPosition, PlayerRole, PlayerState,
    RadioMessage, RoomPhase, TacticalItemType, WinnerSide, VALID_GAME_MODES,
};

const OUT_OF_BOUNDS_GRACE_MS: i64 = 30_000;
const DISCONNECT_GRACE_MS: i64 = 45_000;
const MAX_STORED_PINGS: usize = 30;
const MAX_PLAYERS_PER_ROOM: usize = 50;
const MAX_CUSTOM_POLYGON_POINTS: usize = 200;
const MAX_TAG_FAILS_WINDOW: usize = 5;
const TAG_FAIL_WINDOW_MS: i64 = 10_000;
const OOB_TICK_MS: i64 = 15_000;
const STORAGE_KEY_STATE: &str = "matchState";
const STORAGE_KEY_ROOM_CODE: &str = "roomCode";

#[durable_object]
pub struct GameRoom {
    state: State,
    #[allow(dead_code)]
    env: Env,
    match_state: RefCell<Option<MatchState>>,
    tag_fail_history: RefCell<HashMap<String, Vec<i64>>>,
    last_oob_tick_at: Cell<i64>,
}

impl DurableObject for GameRoom {
    fn new(state: State, env: Env) -> Self {
        Self {
            state,
            env,
            match_state: RefCell::new(None),
            tag_fail_history: RefCell::new(HashMap::new()),
            last_oob_tick_at: Cell::new(0),
        }
    }

    async fn fetch(&self, req: Request) -> Result<Response> {
        let url = req.url()?;
        let Some(room_code) = parse_room_code(url.path()) else {
            return Response::error("Not found", 404);
        };

        let upgrade = req
            .headers()
            .get("Upgrade")?
            .unwrap_or_default()
            .to_lowercase();
        if upgrade != "websocket" {
            return Response::error("Expected WebSocket upgrade", 426);
        }

        if self.state.get_websockets().len() >= MAX_PLAYERS_PER_ROOM + 10 {
            return Response::error("Room is full", 503);
        }

        self.ensure_state(Some(&room_code)).await?;

        let pair = WebSocketPair::new()?;
        self.state.accept_web_socket(&pair.server);

        let initial_attachment = PlayerAttachment {
            id: String::new(),
            nickname: String::new(),
            role: PlayerRole::Runner,
            is_host: false,
        };
        let _ = pair.server.serialize_attachment(&initial_attachment);

        Response::from_websocket(pair.client)
    }

    async fn websocket_message(
        &self,
        ws: WebSocket,
        message: WebSocketIncomingMessage,
    ) -> Result<()> {
        let WebSocketIncomingMessage::String(raw) = message else {
            return Ok(());
        };
        if raw.len() > 560_000 {
            self.send_error(&ws, "Message payload too large.");
            return Ok(());
        }

        let parsed: ClientMessage = match serde_json::from_str(&raw) {
            Ok(m) => m,
            Err(_) => {
                self.send_error(&ws, "Invalid JSON payload");
                return Ok(());
            }
        };

        if let ClientMessage::Ping { ts } = parsed {
            let reply_ts = ts.filter(|n| n.is_finite()).unwrap_or_else(|| now_ms() as f64);
            let _ = ws.send(&serde_json::json!({ "type": "pong", "ts": reply_ts }));
            return Ok(());
        }

        let mut st = self.ensure_state(None).await?;
        let attachment = ws
            .deserialize_attachment::<PlayerAttachment>()
            .ok()
            .flatten();
        let now = now_ms();

        match parsed {
            ClientMessage::Ping { .. } => {}
            ClientMessage::Join {
                player_id,
                nickname,
                role,
            } => {
                self.handle_join(&ws, &mut st, player_id, nickname, role, now)
                    .await?;
            }
            ClientMessage::UpdateConfig { config } => {
                let Some(att_id) = attachment_id(&attachment) else {
                    return Ok(());
                };
                let is_host = st.players.get(&att_id).is_some_and(|p| p.is_host);
                if !is_host || st.phase != RoomPhase::Lobby {
                    return Ok(());
                }
                if let Some(patch) = config {
                    apply_config_update(&mut st, patch);
                    self.save_state(&st).await?;
                    self.broadcast_room_state(&st, now, None);
                }
            }
            ClientMessage::SetRole {
                target_player_id,
                role,
            } => {
                let Some(att_id) = attachment_id(&attachment) else {
                    return Ok(());
                };
                if st.phase != RoomPhase::Lobby {
                    return Ok(());
                }
                let Some(actor_is_host) = st.players.get(&att_id).map(|p| p.is_host) else {
                    return Ok(());
                };
                if !actor_is_host && att_id != target_player_id {
                    return Ok(());
                }
                if let Some(target) = st.players.get_mut(&target_player_id) {
                    target.role = role;
                    let target_clone = target.clone();
                    self.sync_attachment_for_player(&target_clone);
                    self.save_state(&st).await?;
                    self.broadcast_room_state(&st, now, None);
                }
            }
            ClientMessage::StartMatch => {
                let Some(att_id) = attachment_id(&attachment) else {
                    return Ok(());
                };
                let is_host = st.players.get(&att_id).is_some_and(|p| p.is_host);
                if !is_host || st.phase != RoomPhase::Lobby {
                    return Ok(());
                }
                let player_count = st.players.len();
                if player_count < 3 {
                    self.send_error(
                        &ws,
                        &format!(
                            "Need at least 3 players to start a match ({}/3 ready).",
                            player_count
                        ),
                    );
                    return Ok(());
                }
                self.start_match(&mut st, now).await?;
            }
            ClientMessage::LocationUpdate { lat, lng, health } => {
                let Some(att_id) = attachment_id(&attachment) else {
                    return Ok(());
                };
                self.handle_location_update(&mut st, &att_id, lat, lng, now, health)
                    .await?;
            }
            ClientMessage::TagSelf => {
                let Some(att_id) = attachment_id(&attachment) else {
                    return Ok(());
                };
                self.handle_tag_self(&mut st, &att_id, now).await?;
            }
            ClientMessage::TagByCode { tag_code } => {
                let Some(att_id) = attachment_id(&attachment) else {
                    return Ok(());
                };
                self.handle_tag_by_code(&ws, &mut st, &att_id, &tag_code, now)
                    .await?;
            }
            ClientMessage::ClaimTag {
                target_runner_id,
                ble_verified,
            } => {
                let Some(att_id) = attachment_id(&attachment) else {
                    return Ok(());
                };
                self.handle_claim_tag(
                    &ws,
                    &mut st,
                    &att_id,
                    target_runner_id,
                    ble_verified.unwrap_or(false),
                    now,
                )
                .await?;
            }
            ClientMessage::RespondTagClaim { claim_id, action } => {
                let Some(att_id) = attachment_id(&attachment) else {
                    return Ok(());
                };
                self.handle_respond_tag_claim(&ws, &mut st, &att_id, &claim_id, &action, now)
                    .await?;
            }
            ClientMessage::ResolveTagClaim { claim_id, decision } => {
                let Some(att_id) = attachment_id(&attachment) else {
                    return Ok(());
                };
                self.handle_resolve_tag_claim(&ws, &mut st, &att_id, &claim_id, &decision, now)
                    .await?;
            }
            ClientMessage::HostForceTag { target_runner_id } => {
                let Some(att_id) = attachment_id(&attachment) else {
                    return Ok(());
                };
                self.handle_host_force_tag(&ws, &mut st, &att_id, &target_runner_id, now)
                    .await?;
            }
            ClientMessage::UseItem { item } => {
                let Some(att_id) = attachment_id(&attachment) else {
                    return Ok(());
                };
                self.handle_use_item(&ws, &mut st, &att_id, item, now)
                    .await?;
            }
            ClientMessage::RadioMessage {
                text,
                audio_base64,
                duration_ms,
            } => {
                let Some(att_id) = attachment_id(&attachment) else {
                    return Ok(());
                };
                self.handle_radio_message(&ws, &st, &att_id, text, audio_base64, duration_ms, now);
            }
            ClientMessage::DevReveal { passcode } => {
                let Some(att_id) = attachment_id(&attachment) else {
                    return Ok(());
                };
                self.handle_dev_reveal(&ws, &mut st, &att_id, &passcode, now)
                    .await?;
            }
            ClientMessage::EndMatch => {
                let Some(att_id) = attachment_id(&attachment) else {
                    return Ok(());
                };
                let is_host = st.players.get(&att_id).is_some_and(|p| p.is_host);
                if !is_host || !matches!(st.phase, RoomPhase::HeadStart | RoomPhase::Active) {
                    return Ok(());
                }
                self.end_match(&mut st, WinnerSide::Runners, "Host ended the match.", now)
                    .await?;
            }
            ClientMessage::PlayAgain => {
                let Some(att_id) = attachment_id(&attachment) else {
                    return Ok(());
                };
                let is_host = st.players.get(&att_id).is_some_and(|p| p.is_host);
                if !is_host || st.phase != RoomPhase::Ended {
                    return Ok(());
                }
                self.reset_to_lobby(&mut st, now).await?;
            }
        }

        Ok(())
    }

    async fn websocket_close(
        &self,
        ws: WebSocket,
        _code: usize,
        _reason: String,
        _was_clean: bool,
    ) -> Result<()> {
        self.handle_disconnect(&ws).await
    }

    async fn websocket_error(&self, ws: WebSocket, _error: worker::Error) -> Result<()> {
        self.handle_disconnect(&ws).await
    }

    async fn alarm(&self) -> Result<Response> {
        let sockets = self.state.get_websockets();
        if sockets.is_empty() {
            self.cleanup_room().await?;
            return Response::ok("ok");
        }

        let mut st = self.ensure_state(None).await?;
        if !matches!(st.phase, RoomPhase::HeadStart | RoomPhase::Active) {
            self.state.storage().delete_alarm().await?;
            return Response::ok("ok");
        }

        let now = now_ms();
        let mut changed = false;
        let mut event_to_broadcast: Option<&'static str> = None;

        // 0. Full round timer expired -> Runners win!
        if st.round_ends_at.is_some_and(|end| now >= end) {
            self.end_match(
                &mut st,
                WinnerSide::Runners,
                "Time expired — Runners survived!",
                now,
            )
            .await?;
            return Response::ok("ok");
        }

        // 1. Head start -> Active transition
        if st.phase == RoomPhase::HeadStart
            && st.head_start_ends_at.is_some_and(|end| now >= end)
        {
            st.phase = RoomPhase::Active;
            st.next_ping_at = Some(now + (st.config.ping_interval_seconds as i64) * 1000);
            let active_ms = ((st.round_ends_at.unwrap_or(now + 600_000)) - now).max(60_000);
            let reserve_ms = ((active_ms as f64) * 0.15).floor() as i64;
            let reserve_ms = reserve_ms.min(300_000);
            let shrink_window_ms = (active_ms - reserve_ms).max(30_000);
            st.next_zone_shrink_at = Some(now + shrink_window_ms);
            changed = true;
            event_to_broadcast = Some("hunt_started");
        }

        // 2. Periodic Runner ping
        if st.phase == RoomPhase::Active && st.next_ping_at.is_some_and(|next| now >= next) {
            generate_ping_snapshot(&mut st, now, true);
            st.next_ping_at = Some(now + (st.config.ping_interval_seconds as i64) * 1000);
            changed = true;
            event_to_broadcast = Some("ping_drop");
        }

        // 3. Continuous Safe Zone shrink
        if st.phase == RoomPhase::Active
            && st.head_start_ends_at.is_some()
            && st.next_zone_shrink_at.is_some()
        {
            update_continuous_zone_radius(&mut st, now);
            if st.config.mode == GameMode::Curfew
                && st.next_curfew_shift_at.is_some_and(|next| now >= next)
            {
                let base_center = st.base_zone_center.unwrap_or(st.config.zone_center);
                let shift_meters = (st.current_zone_radius_meters * 0.25).min(80.0);
                let angle = (random_u32() as f64 / u32::MAX as f64) * 2.0 * PI;
                let d_lat = (angle.cos() * shift_meters) / 6_371_000.0;
                let cos_lat = ((base_center.lat * PI) / 180.0).cos().max(0.01);
                let d_lng = (angle.sin() * shift_meters) / (6_371_000.0 * cos_lat);
                st.config.zone_center = LatLng {
                    lat: (base_center.lat + (d_lat * 180.0) / PI).clamp(-90.0, 90.0),
                    lng: normalize_lng(base_center.lng + (d_lng * 180.0) / PI),
                };
                st.next_curfew_shift_at = Some(now + 90_000);
                event_to_broadcast = event_to_broadcast.or(Some("zone_shrink"));
            }
            if st.next_zone_shrink_at.is_some_and(|end| now >= end) {
                st.current_zone_radius_meters = st.config.min_zone_radius_meters;
                st.next_zone_shrink_at = None;
                event_to_broadcast = event_to_broadcast.or(Some("zone_shrink"));
            }
            reevaluate_all_out_of_bounds(&mut st, now);
            self.last_oob_tick_at.set(now);
            changed = true;
        }

        // 4. Out-of-bounds 30s exposure check
        for player in st.players.values_mut() {
            if player.role == PlayerRole::Runner && !player.eliminated && !player.is_out_of_bounds_exposed {
                if let Some(since) = player.out_of_bounds_since {
                    if now - since >= OUT_OF_BOUNDS_GRACE_MS {
                        player.is_out_of_bounds_exposed = true;
                        changed = true;
                        event_to_broadcast = event_to_broadcast.or(Some("oob_exposed"));
                    }
                }
            }
        }

        // 5. Clear expired developer reveal & contested ping windows
        for player in st.players.values_mut() {
            if player.dev_reveal_until.is_some_and(|until| now >= until) {
                player.dev_reveal_until = None;
                changed = true;
            }
            if player.contested_ping_until.is_some_and(|until| now >= until) {
                player.contested_ping_until = None;
                changed = true;
            }
        }

        // 5b. Resolve expired pending tag claims (Hybrid 3-Tier Tag System)
        let expired_claims: Vec<crate::types::PendingTagClaim> = st
            .pending_claims
            .values()
            .filter(|c| now >= c.expires_at)
            .cloned()
            .collect();
        for claim in expired_claims {
            st.pending_claims.remove(&claim.runner_id);
            let runner_disconnected = st
                .players
                .get(&claim.runner_id)
                .is_some_and(|p| p.disconnected_at.is_some());
            if !claim.disputed || runner_disconnected {
                // Ignored (undisputed) or disconnected during claim -> auto-tag!
                self.handle_tag_self(&mut st, &claim.runner_id, now).await?;
                if st.phase == RoomPhase::Ended {
                    return Response::ok("ok");
                }
                event_to_broadcast = Some("tag_claim_auto_tagged");
            } else {
                event_to_broadcast = event_to_broadcast.or(Some("tag_claim_expired"));
            }
            changed = true;
        }

        // 6. Prune players disconnected past grace period
        let stale_ids: Vec<String> = st
            .players
            .iter()
            .filter_map(|(id, p)| {
                p.disconnected_at
                    .filter(|dc| now - dc >= DISCONNECT_GRACE_MS)
                    .map(|_| id.clone())
            })
            .collect();
        for id in stale_ids {
            if let Some(removed) = st.players.remove(&id) {
                if removed.is_host {
                    if let Some(next_host) = st.players.values_mut().next() {
                        next_host.is_host = true;
                        let clone = next_host.clone();
                        self.sync_attachment_for_player(&clone);
                    }
                }
                changed = true;
            }
        }

        if matches!(st.phase, RoomPhase::HeadStart | RoomPhase::Active) {
            if count_active_runners(&st) == 0 {
                self.end_match(
                    &mut st,
                    WinnerSide::Hunters,
                    "All runners left or were tagged!",
                    now,
                )
                .await?;
                return Response::ok("ok");
            }
            let active_hunters = st
                .players
                .values()
                .filter(|p| p.role == PlayerRole::Hunter && p.disconnected_at.is_none())
                .count();
            if active_hunters == 0 {
                self.end_match(
                    &mut st,
                    WinnerSide::Runners,
                    "All hunters disconnected!",
                    now,
                )
                .await?;
                return Response::ok("ok");
            }
        }

        if changed {
            self.save_state(&st).await?;
            self.broadcast_room_state(&st, now, event_to_broadcast);
        }

        self.schedule_next_alarm(&st).await?;
        Response::ok("ok")
    }
}

impl GameRoom {
    async fn ensure_state(&self, room_code_hint: Option<&str>) -> Result<MatchState> {
        if let Some(cached) = self.match_state.borrow().as_ref() {
            return Ok(cached.clone());
        }

        if let Some(stored) = self.state.storage().get::<MatchState>(STORAGE_KEY_STATE).await? {
            *self.match_state.borrow_mut() = Some(stored.clone());
            return Ok(stored);
        }

        let stored_code = match room_code_hint {
            Some(c) => c.to_string(),
            None => self
                .state
                .storage()
                .get::<String>(STORAGE_KEY_ROOM_CODE)
                .await?
                .unwrap_or_else(|| "SHADOW".to_string()),
        };

        let fresh = MatchState {
            room_code: stored_code.clone(),
            phase: RoomPhase::Lobby,
            config: MatchConfig::default(),
            base_zone_center: None,
            initial_runner_count: None,
            started_at: None,
            head_start_ends_at: None,
            round_ends_at: None,
            next_ping_at: None,
            next_zone_shrink_at: None,
            next_curfew_shift_at: None,
            current_zone_radius_meters: MatchConfig::default().initial_zone_radius_meters,
            players: HashMap::new(),
            pings: Vec::new(),
            winner: None,
            ended_reason: None,
            match_duration_seconds: None,
            pending_claims: HashMap::new(),
        };

        self.state
            .storage()
            .put(STORAGE_KEY_ROOM_CODE, &stored_code)
            .await?;
        self.save_state(&fresh).await?;
        Ok(fresh)
    }

    async fn save_state(&self, st: &MatchState) -> Result<()> {
        *self.match_state.borrow_mut() = Some(st.clone());
        self.state.storage().put(STORAGE_KEY_STATE, st).await
    }

    async fn handle_join(
        &self,
        ws: &WebSocket,
        st: &mut MatchState,
        player_id: Option<String>,
        nickname: Option<String>,
        role: Option<PlayerRole>,
        now: i64,
    ) -> Result<()> {
        let Some(raw_id) = player_id else {
            self.send_error(ws, "Missing playerId");
            return Ok(());
        };
        let clean_id = raw_id.trim().to_string();
        if !is_valid_player_id(&clean_id) {
            self.send_error(ws, "Invalid playerId");
            return Ok(());
        }

        let nick_raw = nickname.unwrap_or_default().trim().to_string();
        let clean_name: String = if nick_raw.is_empty() {
            "Player".into()
        } else {
            nick_raw.chars().take(20).collect()
        };

        if let Ok(Some(prev_att)) = ws.deserialize_attachment::<PlayerAttachment>() {
            if !prev_att.id.is_empty() && prev_att.id != clean_id {
                let still_owned = self.state.get_websockets().into_iter().any(|s| {
                    s.deserialize_attachment::<PlayerAttachment>()
                        .ok()
                        .flatten()
                        .is_some_and(|a| a.id == prev_att.id)
                });
                if !still_owned {
                    st.players.remove(&prev_att.id);
                }
            }
        }

        let has_any_host = st.players.values().any(|p| p.is_host);
        let attachment: PlayerAttachment;

        if let Some(existing) = st.players.get_mut(&clean_id) {
            existing.nickname = clean_name;
            existing.disconnected_at = None;
            attachment = PlayerAttachment {
                id: existing.id.clone(),
                nickname: existing.nickname.clone(),
                role: existing.role,
                is_host: existing.is_host,
            };
        } else {
            if st.players.len() >= MAX_PLAYERS_PER_ROOM {
                self.send_error(ws, "Room is full (max 50 players).");
                return Ok(());
            }
            let assigned_role = if st.phase == RoomPhase::Lobby {
                role.unwrap_or(if has_any_host {
                    PlayerRole::Runner
                } else {
                    PlayerRole::Hunter
                })
            } else {
                PlayerRole::Spectator
            };

            let player = PlayerState {
                id: clean_id.clone(),
                nickname: clean_name,
                role: assigned_role,
                is_host: !has_any_host,
                last_position: None,
                out_of_bounds_since: None,
                is_out_of_bounds_exposed: false,
                ghost_cloak_active: false,
                dev_reveal_until: None,
                tag_code: None,
                eliminated: false,
                disconnected_at: None,
                eliminated_at: None,
                matched_at: None,
                health_details: None,
                items_remaining: ItemsRemaining::default(),
                disputes_used: 0,
                contested_ping_until: None,
            };
            attachment = PlayerAttachment {
                id: player.id.clone(),
                nickname: player.nickname.clone(),
                role: player.role,
                is_host: player.is_host,
            };
            st.players.insert(clean_id, player);
        }

        let _ = ws.serialize_attachment(&attachment);
        self.save_state(st).await?;
        self.broadcast_room_state(st, now, None);
        Ok(())
    }

    async fn start_match(&self, st: &mut MatchState, now: i64) -> Result<()> {
        if st.config.is_random_mode {
            let pick = VALID_GAME_MODES[(random_u32() as usize) % VALID_GAME_MODES.len()];
            st.config.mode = pick;
        }

        st.base_zone_center = Some(st.config.zone_center);
        st.phase = RoomPhase::HeadStart;
        st.started_at = Some(now);
        let head_start_end = now + (st.config.head_start_seconds as i64) * 1000;
        st.head_start_ends_at = Some(head_start_end);
        let total_secs = st
            .config
            .match_duration_limit_seconds
            .max(st.config.head_start_seconds + 60.0);
        st.round_ends_at = Some(now + (total_secs as i64) * 1000);
        st.next_ping_at = None;
        st.next_zone_shrink_at = None;
        st.next_curfew_shift_at = if st.config.mode == GameMode::Curfew {
            Some(head_start_end + 90_000)
        } else {
            None
        };
        st.current_zone_radius_meters = st.config.initial_zone_radius_meters;
        st.pings.clear();
        st.winner = None;
        st.ended_reason = None;
        st.match_duration_seconds = None;
        st.pending_claims.clear();

        let mut ids: Vec<String> = st.players.keys().cloned().collect();
        for i in (1..ids.len()).rev() {
            let j = (random_u32() as usize) % (i + 1);
            ids.swap(i, j);
        }

        let hunter_count = ids.len().div_ceil(5).max(1);
        st.initial_runner_count = Some(ids.len().saturating_sub(hunter_count));

        for (idx, id) in ids.iter().enumerate() {
            if let Some(player) = st.players.get_mut(id) {
                player.role = if idx < hunter_count {
                    PlayerRole::Hunter
                } else {
                    PlayerRole::Runner
                };
                player.out_of_bounds_since = None;
                player.is_out_of_bounds_exposed = false;
                player.ghost_cloak_active = false;
                player.dev_reveal_until = None;
                player.eliminated = false;
                player.eliminated_at = None;
                player.matched_at = Some(now);
                player.disconnected_at = None;
                player.last_position = None;
                player.tag_code = Some(format!("{:06}", 100_000 + (random_u32() % 900_000)));
                player.health_details = Some(HealthDetails {
                    distance_meters: 0.0,
                    calories: 0.0,
                    pace_kmh: 0.0,
                    stamina_percent: 100.0,
                });
                player.items_remaining = ItemsRemaining::default();
                let clone = player.clone();
                self.sync_attachment_for_player(&clone);
            }
        }

        self.tag_fail_history.borrow_mut().clear();
        self.save_state(st).await?;
        self.broadcast_room_state(st, now, Some("match_started"));
        self.schedule_next_alarm(st).await
    }

    async fn handle_location_update(
        &self,
        st: &mut MatchState,
        player_id: &str,
        lat: f64,
        lng: f64,
        now: i64,
        health: Option<HealthDetails>,
    ) -> Result<()> {
        if !lat.is_finite()
            || !lng.is_finite()
            || !(-90.0..=90.0).contains(&lat)
            || !(-180.0..=180.0).contains(&lng)
        {
            return Ok(());
        }

        let Some(player_role) = st.players.get(player_id).map(|p| p.role) else {
            return Ok(());
        };

        let was_exposed = st
            .players
            .get(player_id)
            .is_some_and(|p| p.is_out_of_bounds_exposed);

        if let Some(player) = st.players.get_mut(player_id) {
            if let Some(prev) = player.last_position {
                let dist = haversine_distance_meters(
                    LatLng {
                        lat: prev.lat,
                        lng: prev.lng,
                    },
                    LatLng { lat, lng },
                );
                let dt_sec = ((now - prev.updated_at) as f64 / 1000.0).max(0.25);
                if dt_sec < 12.0 && dist > 40.0 && (dist / dt_sec) > 28.0 {
                    return Ok(());
                }
            }
            if let Some(h) = health {
                player.health_details = Some(HealthDetails {
                    distance_meters: clamp_num(h.distance_meters, 0.0, 1_000_000.0, 0.0),
                    calories: clamp_num(h.calories, 0.0, 100_000.0, 0.0),
                    pace_kmh: clamp_num(h.pace_kmh, 0.0, 120.0, 0.0),
                    stamina_percent: clamp_num(h.stamina_percent, 0.0, 100.0, 100.0),
                });
            }
            player.last_position = Some(PlayerPosition {
                lat,
                lng,
                updated_at: now,
            });
        }

        if player_role == PlayerRole::Runner
            && !st.players.get(player_id).is_some_and(|p| p.eliminated)
            && matches!(st.phase, RoomPhase::HeadStart | RoomPhase::Active)
        {
            update_continuous_zone_radius(st, now);
            if let Some(player) = st.players.get_mut(player_id) {
                update_runner_bounds(&st.config, st.current_zone_radius_meters, player, now);
            }
        }

        self.save_state(st).await?;

        let is_now_exposed = st
            .players
            .get(player_id)
            .is_some_and(|p| p.is_out_of_bounds_exposed);
        let exposure_changed = was_exposed != is_now_exposed;

        match player_role {
            PlayerRole::Runner => {
                self.broadcast_room_state_filtered(st, now, None, |viewer| {
                    if viewer.dev_reveal_until.is_some_and(|u| now < u) {
                        return true;
                    }
                    if viewer.role == PlayerRole::Hunter {
                        return is_now_exposed || exposure_changed;
                    }
                    true
                });
            }
            PlayerRole::Hunter => {
                self.broadcast_room_state_filtered(st, now, None, |viewer| {
                    if viewer.dev_reveal_until.is_some_and(|u| now < u) {
                        return true;
                    }
                    st.config.mode == GameMode::Mrx || viewer.role != PlayerRole::Runner
                });
            }
            PlayerRole::Spectator => {
                self.broadcast_room_state_filtered(st, now, None, |viewer| {
                    if viewer.dev_reveal_until.is_some_and(|u| now < u) {
                        return true;
                    }
                    viewer.role == PlayerRole::Spectator
                });
            }
        }

        if player_role == PlayerRole::Runner
            && matches!(st.phase, RoomPhase::HeadStart | RoomPhase::Active)
        {
            self.schedule_next_alarm(st).await?;
        }

        Ok(())
    }

    async fn handle_tag_self(&self, st: &mut MatchState, player_id: &str, now: i64) -> Result<()> {
        if st.phase != RoomPhase::Active {
            return Ok(());
        }
        let Some(player) = st.players.get_mut(player_id) else {
            return Ok(());
        };
        if player.role != PlayerRole::Runner || player.eliminated {
            return Ok(());
        }

        player.eliminated_at = Some(now);
        player.out_of_bounds_since = None;
        player.is_out_of_bounds_exposed = false;
        player.ghost_cloak_active = false;
        player.eliminated = true;
        st.pending_claims.remove(player_id);
        player.contested_ping_until = None;
        player.role = if st.config.mode == GameMode::Outbreak {
            PlayerRole::Hunter
        } else {
            PlayerRole::Spectator
        };
        let clone = player.clone();
        self.sync_attachment_for_player(&clone);

        if count_active_runners(st) == 0 {
            self.end_match(
                st,
                WinnerSide::Hunters,
                "All runners have been tagged!",
                now,
            )
            .await?;
            return Ok(());
        }

        self.save_state(st).await?;
        let event = if st.config.mode == GameMode::Imposter {
            None
        } else {
            Some("player_tagged")
        };
        self.broadcast_room_state(st, now, event);
        Ok(())
    }

    async fn handle_tag_by_code(
        &self,
        ws: &WebSocket,
        st: &mut MatchState,
        hunter_id: &str,
        raw_code: &str,
        now: i64,
    ) -> Result<()> {
        if st.phase != RoomPhase::Active {
            return Ok(());
        }
        if !st
            .players
            .get(hunter_id)
            .is_some_and(|p| p.role == PlayerRole::Hunter)
        {
            return Ok(());
        }

        let mut fails = {
            let history = self.tag_fail_history.borrow();
            history
                .get(hunter_id)
                .cloned()
                .unwrap_or_default()
                .into_iter()
                .filter(|ts| now - ts < TAG_FAIL_WINDOW_MS)
                .collect::<Vec<_>>()
        };

        if fails.len() >= MAX_TAG_FAILS_WINDOW {
            self.send_error(ws, "Too many wrong codes — wait a few seconds.");
            return Ok(());
        }

        let clean_code = raw_code.trim();
        let target_id = st
            .players
            .values()
            .find(|p| {
                p.role == PlayerRole::Runner
                    && !p.eliminated
                    && p.tag_code.as_deref() == Some(clean_code)
            })
            .map(|p| p.id.clone());

        let Some(target_id) = target_id else {
            fails.push(now);
            self.tag_fail_history
                .borrow_mut()
                .insert(hunter_id.to_string(), fails);
            self.send_error(ws, "Invalid or inactive Runner Tag Code.");
            return Ok(());
        };

        self.tag_fail_history.borrow_mut().remove(hunter_id);
        self.handle_tag_self(st, &target_id, now).await
    }

    async fn handle_dev_reveal(
        &self,
        _ws: &WebSocket,
        _st: &mut MatchState,
        _player_id: &str,
        _passcode: &str,
        _now: i64,
    ) -> Result<()> {
        // Disabled in production builds for stealth integrity.
        Ok(())
    }

    async fn handle_claim_tag(
        &self,
        ws: &WebSocket,
        st: &mut MatchState,
        hunter_id: &str,
        target_runner_id: Option<String>,
        ble_verified: bool,
        now: i64,
    ) -> Result<()> {
        if st.phase != RoomPhase::Active {
            self.send_error(ws, "Tag claims are only available once the hunt starts.");
            return Ok(());
        }
        let Some(hunter) = st.players.get(hunter_id) else {
            return Ok(());
        };
        if hunter.role != PlayerRole::Hunter {
            self.send_error(ws, "Only Hunters can claim a tag.");
            return Ok(());
        }
        let Some(h_pos) = hunter.last_position else {
            self.send_error(ws, "Waiting for your GPS lock before claiming a tag.");
            return Ok(());
        };
        let hunter_nick = hunter.nickname.clone();

        // Pick requested runner (if valid) or closest active runner.
        let mut best: Option<(String, String, f64)> = None;
        for p in st.players.values() {
            if p.role != PlayerRole::Runner || p.eliminated {
                continue;
            }
            if let Some(ref tid) = target_runner_id {
                if &p.id != tid {
                    continue;
                }
            }
            let Some(r_pos) = p.last_position else {
                continue;
            };
            let d = haversine_distance_meters(
                LatLng { lat: h_pos.lat, lng: h_pos.lng },
                LatLng { lat: r_pos.lat, lng: r_pos.lng },
            );
            if best.as_ref().is_none_or(|b| d < b.2) {
                best = Some((p.id.clone(), p.nickname.clone(), d));
            }
        }

        let Some((runner_id, runner_nick, dist_m)) = best else {
            self.send_error(ws, "No active Runner with GPS found nearby.");
            return Ok(());
        };

        // Tier 2 (BLE + GPS <= 25m) or Tier 3 (GPS-only <= 15m).
        let max_dist = if ble_verified { 25.0 } else { 15.0 };
        if dist_m > max_dist {
            self.send_error(
                ws,
                &format!(
                    "Too far ({dist_m:.0} m away). Get within {max_dist:.0} m to claim a tag."
                ),
            );
            return Ok(());
        }

        if st.pending_claims.contains_key(&runner_id) {
            self.send_error(ws, "A tag claim is already active for that Runner.");
            return Ok(());
        }

        let runner_disputes_used = st
            .players
            .get(&runner_id)
            .map(|p| p.disputes_used)
            .unwrap_or(0);
        let claim_id = format!("clm-{now}-{}", random_u32());
        let claim = crate::types::PendingTagClaim {
            claim_id,
            hunter_id: hunter_id.to_string(),
            hunter_nickname: hunter_nick,
            runner_id: runner_id.clone(),
            runner_nickname: runner_nick,
            distance_meters: dist_m,
            ble_verified,
            created_at: now,
            expires_at: now + 15_000,
            disputed: false,
            runner_disputes_used,
        };
        st.pending_claims.insert(runner_id, claim);
        self.save_state(st).await?;
        self.broadcast_room_state(st, now, Some("tag_claim_created"));
        self.schedule_next_alarm(st).await
    }

    async fn handle_respond_tag_claim(
        &self,
        ws: &WebSocket,
        st: &mut MatchState,
        runner_id: &str,
        claim_id: &str,
        action: &str,
        now: i64,
    ) -> Result<()> {
        let Some(claim) = st.pending_claims.get(runner_id).cloned() else {
            return Ok(());
        };
        if claim.claim_id != claim_id {
            return Ok(());
        }

        if action == "confirm" {
            self.handle_tag_self(st, runner_id, now).await?;
            return Ok(());
        }

        if action == "dispute" {
            if claim.ble_verified {
                self.send_error(
                    ws,
                    "Bluetooth arm's-reach tag cannot be disputed. Ask the Host to review.",
                );
                return Ok(());
            }
            let used = st
                .players
                .get(runner_id)
                .map(|p| p.disputes_used)
                .unwrap_or(0);
            if used >= 1 {
                // 2nd dispute attempt -> auto-tag immediately!
                self.handle_tag_self(st, runner_id, now).await?;
                return Ok(());
            }
            if let Some(p) = st.players.get_mut(runner_id) {
                p.disputes_used = used + 1;
                // 20-second live ping reveal penalty (no awkward photo needed!)
                p.contested_ping_until = Some(now + 20_000);
            }
            if let Some(c) = st.pending_claims.get_mut(runner_id) {
                c.disputed = true;
                c.runner_disputes_used = used + 1;
                c.expires_at = now + 20_000;
            }
            self.save_state(st).await?;
            self.broadcast_room_state(st, now, Some("tag_claim_disputed"));
            self.schedule_next_alarm(st).await?;
        }
        Ok(())
    }

    async fn handle_resolve_tag_claim(
        &self,
        ws: &WebSocket,
        st: &mut MatchState,
        actor_id: &str,
        claim_id: &str,
        decision: &str,
        now: i64,
    ) -> Result<()> {
        if !st.players.get(actor_id).is_some_and(|p| p.is_host) {
            self.send_error(ws, "Only the Host can resolve tag claims.");
            return Ok(());
        }
        let target_runner = st
            .pending_claims
            .values()
            .find(|c| c.claim_id == claim_id)
            .map(|c| c.runner_id.clone());
        let Some(runner_id) = target_runner else {
            return Ok(());
        };
        if decision == "confirm" {
            self.handle_tag_self(st, &runner_id, now).await?;
        } else {
            st.pending_claims.remove(&runner_id);
            self.save_state(st).await?;
            self.broadcast_room_state(st, now, Some("tag_claim_dismissed"));
            self.schedule_next_alarm(st).await?;
        }
        Ok(())
    }

    async fn handle_host_force_tag(
        &self,
        ws: &WebSocket,
        st: &mut MatchState,
        actor_id: &str,
        target_runner_id: &str,
        now: i64,
    ) -> Result<()> {
        if !st.players.get(actor_id).is_some_and(|p| p.is_host) {
            self.send_error(ws, "Only the Host can force-tag a Runner.");
            return Ok(());
        }
        self.handle_tag_self(st, target_runner_id, now).await
    }

    async fn handle_use_item(
        &self,
        ws: &WebSocket,
        st: &mut MatchState,
        player_id: &str,
        item: TacticalItemType,
        now: i64,
    ) -> Result<()> {
        if !st.config.items_enabled {
            self.send_error(ws, "Tactical items are disabled in this match");
            return Ok(());
        }
        if !matches!(st.phase, RoomPhase::Active | RoomPhase::HeadStart) {
            return Ok(());
        }

        let Some(player) = st.players.get(player_id) else {
            return Ok(());
        };
        if player.items_remaining.get(item) <= 0 {
            let name = match item {
                TacticalItemType::GhostCloak => "ghost_cloak",
                TacticalItemType::Decoy => "decoy",
                TacticalItemType::PulseScan => "pulse_scan",
            };
            self.send_error(ws, &format!("No {name} remaining"));
            return Ok(());
        }

        match item {
            TacticalItemType::GhostCloak => {
                let Some(p) = st.players.get_mut(player_id) else {
                    return Ok(());
                };
                if p.role != PlayerRole::Runner {
                    return Ok(());
                }
                p.items_remaining.dec(item);
                p.ghost_cloak_active = true;
                self.save_state(st).await?;
                self.broadcast_room_state_filtered(st, now, Some("item_used"), |v| v.id == player_id);
            }
            TacticalItemType::Decoy => {
                let Some(p) = st.players.get_mut(player_id) else {
                    return Ok(());
                };
                if p.role != PlayerRole::Runner {
                    return Ok(());
                }
                let Some(pos) = p.last_position else {
                    return Ok(());
                };
                p.items_remaining.dec(item);
                let snap = PingSnapshot {
                    id: Uuid::new_v4().to_string(),
                    player_id: p.id.clone(),
                    nickname: p.nickname.clone(),
                    lat: pos.lat,
                    lng: pos.lng,
                    timestamp: now,
                    is_decoy: Some(true),
                };
                st.pings.push(snap);
                if st.pings.len() > MAX_STORED_PINGS {
                    let drain = st.pings.len() - MAX_STORED_PINGS;
                    st.pings.drain(0..drain);
                }
                self.save_state(st).await?;
                self.broadcast_room_state(st, now, Some("ping_drop"));
            }
            TacticalItemType::PulseScan => {
                let Some(p) = st.players.get_mut(player_id) else {
                    return Ok(());
                };
                if p.role != PlayerRole::Hunter {
                    return Ok(());
                }
                p.items_remaining.dec(item);
                generate_ping_snapshot(st, now, false);
                self.save_state(st).await?;
                self.broadcast_room_state(st, now, Some("ping_drop"));
            }
        }
        Ok(())
    }

    #[allow(clippy::too_many_arguments)]
    fn handle_radio_message(
        &self,
        ws: &WebSocket,
        st: &MatchState,
        sender_id: &str,
        text: Option<String>,
        audio_base64: Option<String>,
        duration_ms: Option<i64>,
        now: i64,
    ) {
        if !matches!(st.phase, RoomPhase::HeadStart | RoomPhase::Active) {
            return;
        }
        let Some(sender) = st.players.get(sender_id) else {
            return;
        };
        if sender.role != PlayerRole::Hunter && sender.role != PlayerRole::Runner {
            self.send_error(ws, "Spectators cannot transmit on team radio.");
            return;
        }

        let clean_text = text
            .map(|t| t.trim().chars().take(160).collect::<String>())
            .filter(|t| !t.is_empty());
        let clean_audio = audio_base64.filter(|a| {
            !a.is_empty()
                && a.len() <= 520_000
                && a.bytes().all(|b| b.is_ascii_alphanumeric() || b == b'+' || b == b'/' || b == b'=')
        });
        if clean_text.is_none() && clean_audio.is_none() {
            return;
        }

        let payload = RadioMessage {
            id: format!("{}-{now}", sender.id),
            sender_id: sender.id.clone(),
            sender_nickname: sender.nickname.clone(),
            channel: sender.role,
            text: clean_text,
            audio_base64: clean_audio,
            duration_ms: duration_ms.filter(|d| *d > 0),
            timestamp: now,
        };

        let envelope = serde_json::json!({
            "type": "radio_message",
            "data": payload,
        });

        for sock in self.state.get_websockets() {
            let Some(att) = sock
                .deserialize_attachment::<PlayerAttachment>()
                .ok()
                .flatten()
            else {
                continue;
            };
            if att.id.is_empty() {
                continue;
            }
            if let Some(viewer) = st.players.get(&att.id) {
                if viewer.role == sender.role {
                    let _ = sock.send(&envelope);
                }
            }
        }
    }

    async fn end_match(
        &self,
        st: &mut MatchState,
        winner: WinnerSide,
        reason: &str,
        now: i64,
    ) -> Result<()> {
        st.phase = RoomPhase::Ended;
        st.winner = Some(winner);
        st.ended_reason = Some(reason.to_string());
        st.match_duration_seconds = Some(
            st.started_at
                .map(|s| ((now - s) / 1000).max(0))
                .unwrap_or(0),
        );
        st.next_ping_at = None;
        st.next_zone_shrink_at = None;
        st.head_start_ends_at = None;
        st.round_ends_at = None;
        st.pending_claims.clear();

        self.state.storage().delete_alarm().await?;
        self.save_state(st).await?;
        self.broadcast_room_state(st, now, Some("match_ended"));
        Ok(())
    }

    async fn reset_to_lobby(&self, st: &mut MatchState, now: i64) -> Result<()> {
        st.phase = RoomPhase::Lobby;
        if let Some(base) = st.base_zone_center.take() {
            st.config.zone_center = base;
        }
        st.started_at = None;
        st.head_start_ends_at = None;
        st.round_ends_at = None;
        st.next_ping_at = None;
        st.next_zone_shrink_at = None;
        st.next_curfew_shift_at = None;
        st.initial_runner_count = None;
        st.current_zone_radius_meters = st.config.initial_zone_radius_meters;
        st.pings.clear();
        st.winner = None;
        st.ended_reason = None;
        st.match_duration_seconds = None;
        st.pending_claims.clear();

        for player in st.players.values_mut() {
            if player.role == PlayerRole::Spectator {
                player.role = PlayerRole::Runner;
            }
            player.out_of_bounds_since = None;
            player.is_out_of_bounds_exposed = false;
            player.ghost_cloak_active = false;
            player.dev_reveal_until = None;
            player.tag_code = None;
            player.eliminated = false;
            player.eliminated_at = None;
            player.matched_at = None;
            player.last_position = None;
            player.health_details = None;
            player.items_remaining = ItemsRemaining::default();
            player.disputes_used = 0;
            player.contested_ping_until = None;
            let clone = player.clone();
            self.sync_attachment_for_player(&clone);
        }

        self.tag_fail_history.borrow_mut().clear();
        self.state.storage().delete_alarm().await?;
        self.save_state(st).await?;
        self.broadcast_room_state(st, now, None);
        Ok(())
    }

    async fn handle_disconnect(&self, ws: &WebSocket) -> Result<()> {
        let attachment = ws
            .deserialize_attachment::<PlayerAttachment>()
            .ok()
            .flatten();

        // Check how many other sockets remain connected.
        let other_sockets: Vec<WebSocket> = self
            .state
            .get_websockets()
            .into_iter()
            .filter(|s| {
                s.deserialize_attachment::<PlayerAttachment>()
                    .ok()
                    .flatten()
                    .map(|a| a.id)
                    != attachment.as_ref().map(|a| a.id.clone())
                    || s.deserialize_attachment::<PlayerAttachment>()
                        .ok()
                        .flatten()
                        .is_some_and(|a| !a.id.is_empty())
            })
            .collect();

        if self.state.get_websockets().len() <= 1 && attachment.as_ref().is_none_or(|a| a.id.is_empty()) {
            self.cleanup_room().await?;
            return Ok(());
        }

        let Some(att_id) = attachment_id(&attachment) else {
            return Ok(());
        };

        let mut st = self.ensure_state(None).await?;
        let active_sockets = self.state.get_websockets();
        let remaining_others: Vec<&WebSocket> = active_sockets
            .iter()
            .filter(|s| {
                let id = s
                    .deserialize_attachment::<PlayerAttachment>()
                    .ok()
                    .flatten()
                    .map(|a| a.id)
                    .unwrap_or_default();
                !id.is_empty() && id != att_id
            })
            .collect();

        if remaining_others.is_empty() && other_sockets.is_empty() {
            self.cleanup_room().await?;
            return Ok(());
        }

        let still_connected = active_sockets
            .iter()
            .filter(|s| {
                s.deserialize_attachment::<PlayerAttachment>()
                    .ok()
                    .flatten()
                    .is_some_and(|a| a.id == att_id)
            })
            .count()
            > 1;

        if !still_connected {
            if matches!(st.phase, RoomPhase::HeadStart | RoomPhase::Active) {
                if let Some(p) = st.players.get_mut(&att_id) {
                    p.disconnected_at = Some(now_ms());
                }
                self.save_state(&st).await?;
                self.schedule_next_alarm(&st).await?;
                return Ok(());
            }

            if let Some(removed) = st.players.remove(&att_id) {
                if st.players.is_empty() {
                    self.cleanup_room().await?;
                    return Ok(());
                }
                if removed.is_host {
                    if let Some(next_host) = st.players.values_mut().next() {
                        next_host.is_host = true;
                        let clone = next_host.clone();
                        self.sync_attachment_for_player(&clone);
                    }
                }
                self.save_state(&st).await?;
                self.broadcast_room_state(&st, now_ms(), None);
            }
        }
        Ok(())
    }

    async fn cleanup_room(&self) -> Result<()> {
        self.state.storage().delete_alarm().await?;
        self.state.storage().delete_all().await?;
        *self.match_state.borrow_mut() = None;
        self.tag_fail_history.borrow_mut().clear();
        Ok(())
    }

    async fn schedule_next_alarm(&self, st: &MatchState) -> Result<()> {
        let sockets = self.state.get_websockets();
        if sockets.is_empty() || !matches!(st.phase, RoomPhase::HeadStart | RoomPhase::Active) {
            self.state.storage().delete_alarm().await?;
            if sockets.is_empty() {
                self.cleanup_room().await?;
            }
            return Ok(());
        }

        let mut candidates: Vec<i64> = Vec::new();
        if let Some(t) = st.round_ends_at {
            candidates.push(t);
        }
        if st.phase == RoomPhase::HeadStart {
            if let Some(t) = st.head_start_ends_at {
                candidates.push(t);
            }
        }
        if st.phase == RoomPhase::Active {
            if let Some(t) = st.next_ping_at {
                candidates.push(t);
            }
            if let Some(t) = st.next_zone_shrink_at {
                candidates.push(t);
            }
            if let Some(t) = st.next_curfew_shift_at {
                candidates.push(t);
            }
            candidates.push(now_ms().max(self.last_oob_tick_at.get()) + OOB_TICK_MS);
        }

        for p in st.players.values() {
            if let Some(t) = p.dev_reveal_until {
                candidates.push(t);
            }
            if let Some(t) = p.contested_ping_until {
                candidates.push(t);
            }
            if let Some(dc) = p.disconnected_at {
                candidates.push(dc + DISCONNECT_GRACE_MS);
            }
            if p.role == PlayerRole::Runner && !p.eliminated && !p.is_out_of_bounds_exposed {
                if let Some(since) = p.out_of_bounds_since {
                    candidates.push(since + OUT_OF_BOUNDS_GRACE_MS);
                }
            }
        }
        for c in st.pending_claims.values() {
            candidates.push(c.expires_at);
        }

        let Some(min_at) = candidates.into_iter().min() else {
            self.state.storage().delete_alarm().await?;
            return Ok(());
        };

        let next_at = min_at.max(now_ms() + 50);
        let alarm_date = js_sys::Date::new(&worker::wasm_bindgen::JsValue::from_f64(next_at as f64));
        self.state
            .storage()
            .set_alarm(ScheduledTime::new(alarm_date))
            .await?;
        Ok(())
    }

    fn sync_attachment_for_player(&self, player: &PlayerState) {
        let next = PlayerAttachment {
            id: player.id.clone(),
            nickname: player.nickname.clone(),
            role: player.role,
            is_host: player.is_host,
        };
        for ws in self.state.get_websockets() {
            if let Ok(Some(att)) = ws.deserialize_attachment::<PlayerAttachment>() {
                if att.id == player.id {
                    let _ = ws.serialize_attachment(&next);
                }
            }
        }
    }

    fn broadcast_room_state(&self, st: &MatchState, now: i64, event: Option<&str>) {
        self.broadcast_room_state_filtered(st, now, event, |_| true);
    }

    fn broadcast_room_state_filtered<F>(
        &self,
        st: &MatchState,
        now: i64,
        event: Option<&str>,
        predicate: F,
    ) where
        F: Fn(&PlayerState) -> bool,
    {
        for ws in self.state.get_websockets() {
            let Some(att) = ws
                .deserialize_attachment::<PlayerAttachment>()
                .ok()
                .flatten()
            else {
                continue;
            };
            if att.id.is_empty() {
                continue;
            }
            let Some(viewer) = st.players.get(&att.id) else {
                continue;
            };
            if !predicate(viewer) {
                continue;
            }
            let view = build_client_room_view(viewer, st, now);
            let payload = match event {
                Some(ev) => serde_json::json!({
                    "type": "room_state",
                    "event": ev,
                    "data": view,
                }),
                None => serde_json::json!({
                    "type": "room_state",
                    "data": view,
                }),
            };
            let _ = ws.send(&payload);
        }
    }

    fn send_error(&self, ws: &WebSocket, message: &str) {
        let _ = ws.send(&serde_json::json!({
            "type": "error",
            "message": message,
        }));
    }
}

fn now_ms() -> i64 {
    Date::now().as_millis() as i64
}

fn random_u32() -> u32 {
    let mut b = [0u8; 4];
    let _ = getrandom::getrandom(&mut b);
    u32::from_le_bytes(b)
}

fn attachment_id(att: &Option<PlayerAttachment>) -> Option<String> {
    att.as_ref().filter(|a| !a.id.is_empty()).map(|a| a.id.clone())
}

fn is_valid_player_id(id: &str) -> bool {
    !id.is_empty()
        && id.len() <= 64
        && id
            .bytes()
            .all(|b| b.is_ascii_alphanumeric() || b == b'_' || b == b'-')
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

fn clamp_num(val: f64, min: f64, max: f64, fallback: f64) -> f64 {
    if !val.is_finite() {
        fallback
    } else {
        val.clamp(min, max)
    }
}

fn apply_config_update(st: &mut MatchState, patch: MatchConfigPatch) {
    let next_mode = patch.mode.unwrap_or(st.config.mode);
    let next_is_random = patch.is_random_mode.unwrap_or(st.config.is_random_mode);
    let next_initial_r = clamp_num(
        patch
            .initial_zone_radius_meters
            .unwrap_or(st.config.initial_zone_radius_meters),
        100.0,
        2000.0,
        st.config.initial_zone_radius_meters,
    );
    let next_min_r = clamp_num(
        patch
            .min_zone_radius_meters
            .unwrap_or(st.config.min_zone_radius_meters),
        10.0,
        next_initial_r,
        next_initial_r.min(60.0),
    );

    let mut next_poly = st.config.custom_polygon.clone();
    let mut next_center = patch
        .zone_center
        .filter(|c| is_valid_lat_lng(*c))
        .unwrap_or(st.config.zone_center);

    if let Some(raw_poly) = patch.custom_polygon {
        let sanitized: Vec<LatLng> = raw_poly
            .iter()
            .filter_map(is_valid_lat_lng_value)
            .take(MAX_CUSTOM_POLYGON_POINTS)
            .collect();
        if sanitized.len() >= 3 {
            next_center = polygon_centroid(&sanitized);
            next_poly = sanitized;
        } else {
            next_poly = Vec::new();
        }
    }

    st.config = MatchConfig {
        mode: next_mode,
        is_random_mode: next_is_random,
        match_duration_limit_seconds: clamp_num(
            patch
                .match_duration_limit_seconds
                .unwrap_or(st.config.match_duration_limit_seconds),
            300.0,
            3600.0,
            1800.0,
        ),
        head_start_seconds: clamp_num(
            patch.head_start_seconds.unwrap_or(st.config.head_start_seconds),
            10.0,
            600.0,
            120.0,
        ),
        ping_interval_seconds: clamp_num(
            patch
                .ping_interval_seconds
                .unwrap_or(st.config.ping_interval_seconds),
            10.0,
            300.0,
            60.0,
        ),
        zone_shrink_interval_seconds: clamp_num(
            patch
                .zone_shrink_interval_seconds
                .unwrap_or(st.config.zone_shrink_interval_seconds),
            15.0,
            1800.0,
            120.0,
        ),
        zone_shrink_amount_meters: clamp_num(
            patch
                .zone_shrink_amount_meters
                .unwrap_or(st.config.zone_shrink_amount_meters),
            0.0,
            1000.0,
            75.0,
        ),
        items_enabled: patch.items_enabled.unwrap_or(st.config.items_enabled),
        zone_center: next_center,
        initial_zone_radius_meters: next_initial_r,
        min_zone_radius_meters: next_min_r,
        custom_polygon: next_poly,
    };
    st.current_zone_radius_meters = st.config.initial_zone_radius_meters;
}

fn update_continuous_zone_radius(st: &mut MatchState, now: i64) {
    if st.phase != RoomPhase::Active {
        return;
    }
    let (Some(head_end), Some(shrink_end)) = (st.head_start_ends_at, st.next_zone_shrink_at) else {
        return;
    };
    let total_ms = (shrink_end - head_end).max(1000) as f64;
    let elapsed = ((now - head_end) as f64).clamp(0.0, total_ms);
    let fraction = elapsed / total_ms;
    let start_r = st.config.initial_zone_radius_meters;
    let min_r = st.config.min_zone_radius_meters;
    st.current_zone_radius_meters = start_r - (start_r - min_r) * fraction;
}

fn update_runner_bounds(
    config: &MatchConfig,
    current_radius: f64,
    player: &mut PlayerState,
    now: i64,
) {
    if player.eliminated {
        return;
    }
    let Some(pos) = player.last_position else {
        return;
    };
    let lat_lng = LatLng {
        lat: pos.lat,
        lng: pos.lng,
    };
    let outside = if config.custom_polygon.len() >= 3 {
        let init_r = config.initial_zone_radius_meters.max(1.0);
        let factor = clamp_num(current_radius / init_r, 0.05, 1.0, 1.0);
        let scaled = scale_polygon(&config.custom_polygon, factor);
        !is_point_in_polygon(lat_lng, &scaled)
    } else {
        haversine_distance_meters(lat_lng, config.zone_center) > current_radius
    };

    if outside {
        let since = *player.out_of_bounds_since.get_or_insert(now);
        if now - since >= OUT_OF_BOUNDS_GRACE_MS {
            player.is_out_of_bounds_exposed = true;
        }
    } else {
        player.out_of_bounds_since = None;
        player.is_out_of_bounds_exposed = false;
    }
}

fn reevaluate_all_out_of_bounds(st: &mut MatchState, now: i64) {
    let config = st.config.clone();
    let radius = st.current_zone_radius_meters;
    for player in st.players.values_mut() {
        if player.role == PlayerRole::Runner && !player.eliminated {
            update_runner_bounds(&config, radius, player, now);
        }
    }
}

fn count_active_runners(st: &MatchState) -> usize {
    st.players
        .values()
        .filter(|p| p.role == PlayerRole::Runner && !p.eliminated)
        .count()
}

fn generate_ping_snapshot(st: &mut MatchState, now: i64, consume_ghost_cloak: bool) {
    for player in st.players.values_mut() {
        if player.role != PlayerRole::Runner || player.eliminated {
            continue;
        }
        let Some(pos) = player.last_position else {
            continue;
        };
        if player.ghost_cloak_active {
            if consume_ghost_cloak {
                player.ghost_cloak_active = false;
            }
            continue;
        }
        st.pings.push(PingSnapshot {
            id: Uuid::new_v4().to_string(),
            player_id: player.id.clone(),
            nickname: player.nickname.clone(),
            lat: pos.lat,
            lng: pos.lng,
            timestamp: now,
            is_decoy: None,
        });
    }

    if st.pings.len() > MAX_STORED_PINGS {
        let drain = st.pings.len() - MAX_STORED_PINGS;
        st.pings.drain(0..drain);
    }
}
