use crate::types::{
    ClientPingView, ClientPlayerView, ClientRoomView, ClientSelfView, GameMode, MatchState,
    PlayerRole, PlayerState, RoomPhase,
};

/// Projects the authoritative MatchState into a role-filtered ClientRoomView.
///
/// Strictly enforces ShadowTag Server-Side Stealth Rules:
/// - Runners see teammate live positions, and NEVER see Hunter coordinates (except in Mr. X mode).
/// - Hunters see teammate live positions and periodic Runner ping snapshots, and NEVER see
///   Runner live coordinates unless the Runner is out-of-bounds > 30s.
/// - Spectators see all live positions and ping snapshots.
/// - Secret `is_random_mode` is hidden during lobby until the match begins.
/// - Imposter mode keeps eliminated Runners masked as active Runners to other players.
pub fn build_client_room_view(
    viewer: &PlayerState,
    state: &MatchState,
    now: i64,
) -> ClientRoomView {
    let is_imposter_active = state.config.mode == GameMode::Imposter
        && matches!(state.phase, RoomPhase::HeadStart | RoomPhase::Active);

    let players = state
        .players
        .values()
        .map(|player| {
            let mut view = ClientPlayerView {
                id: player.id.clone(),
                nickname: player.nickname.clone(),
                role: player.role,
                is_host: player.is_host,
                last_position: None,
                is_out_of_bounds_exposed: player.is_out_of_bounds_exposed,
                ghost_cloak_active: None,
                health_details: None,
            };

            if player.id == viewer.id {
                view.last_position = player.last_position;
                view.ghost_cloak_active = Some(player.ghost_cloak_active);
                view.health_details = player.health_details;
                return view;
            }

            if viewer.role == PlayerRole::Spectator {
                view.last_position = player.last_position;
                view.health_details = player.health_details;
                return view;
            }

            if viewer.role == PlayerRole::Runner {
                if player.role == PlayerRole::Runner || state.config.mode == GameMode::Mrx {
                    view.last_position = player.last_position;
                    view.health_details = player.health_details;
                }
                if is_imposter_active && player.role == PlayerRole::Spectator {
                    view.role = PlayerRole::Runner;
                    view.last_position = player.last_position;
                    view.health_details = player.health_details;
                }
                return view;
            }

            // viewer.role == PlayerRole::Hunter
            if player.role == PlayerRole::Hunter {
                view.last_position = player.last_position;
                view.health_details = player.health_details;
                return view;
            }

            if is_imposter_active && player.role == PlayerRole::Spectator {
                view.role = PlayerRole::Runner;
            }

            if player.role == PlayerRole::Runner
                && (player.is_out_of_bounds_exposed
                    || player.contested_ping_until.is_some_and(|u| now < u))
            {
                view.last_position = player.last_position;
                view.health_details = player.health_details;
            }

            view
        })
        .collect();

    let pings = state
        .pings
        .iter()
        .map(|ping| ClientPingView {
            id: ping.id.clone(),
            player_id: ping.player_id.clone(),
            nickname: ping.nickname.clone(),
            lat: ping.lat,
            lng: ping.lng,
            timestamp: ping.timestamp,
            age_seconds: ((now - ping.timestamp) / 1000).max(0),
        })
        .collect();

    let mut config_view = state.config.clone();
    if state.phase == RoomPhase::Lobby && config_view.is_random_mode {
        config_view.mode = GameMode::Classic;
    }

    let self_view = ClientSelfView {
        id: viewer.id.clone(),
        nickname: viewer.nickname.clone(),
        role: viewer.role,
        is_host: viewer.is_host,
        last_position: viewer.last_position,
        out_of_bounds_since: viewer.out_of_bounds_since,
        is_out_of_bounds_exposed: viewer.is_out_of_bounds_exposed,
        ghost_cloak_active: viewer.ghost_cloak_active,
        tag_code: viewer.tag_code.clone(),
        eliminated: viewer.eliminated,
        health_details: viewer.health_details,
        items_remaining: viewer.items_remaining.clone(),
    };

    let pending_claims = state
        .pending_claims
        .values()
        .filter(|c| {
            viewer.is_host
                || viewer.role == PlayerRole::Spectator
                || c.runner_id == viewer.id
                || c.hunter_id == viewer.id
        })
        .cloned()
        .collect();

    ClientRoomView {
        room_code: state.room_code.clone(),
        phase: state.phase,
        config: config_view,
        initial_runner_count: state.initial_runner_count,
        started_at: state.started_at,
        head_start_ends_at: state.head_start_ends_at,
        round_ends_at: state.round_ends_at,
        next_ping_at: state.next_ping_at,
        next_zone_shrink_at: state.next_zone_shrink_at,
        current_zone_radius_meters: state.current_zone_radius_meters,
        self_view,
        players,
        pings,
        winner: state.winner,
        ended_reason: state.ended_reason.clone(),
        match_duration_seconds: state.match_duration_seconds,
        pending_claims,
    }
}
