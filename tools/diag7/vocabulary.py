"""Static vocabulary for the local viewer. Never echo free-form fields from logs."""

# Identifiers in coop_diag.lua are one-based and append-only.
SOURCES = tuple("""
autoload avatar boats boxes build_sync build_view
cargo cargo_deck chests coop_diag deck_boxes deck_finish
enemy_sync experience fabricator_inputs fabricator_visual gear guest_profile
helm_sync main mobs mooring_length mooring_recovery nametag
network night_claim night_contact night_diag night_light night_recheck
night_watch peer_presence phone_daily phone_early phone_exchange phone_journal
phone_sync power printer_mount quests recycler recycler_intake
recycler_output recycler_timer restore_ids rot runtime_actor save_import
shark_health shark_sync ship_readback swarm_history swarm_match swarm_motion
swarm_origin swarm_view sync_core water_debt water_diag wave_clock
weather_field weather_sync world_clock world_sync power_meter
""".split())

OPERATIONS = {
    "boat": frozenset("ejected helm hull jump peer_helm".split()),
    "build": frozenset("""
        ack_rx ack_timeout ack_tx bat_capacity bat_compare bat_tx binding body_reject
        completion create describe end_play gen_first gen_register gen_remove landing
        load_read meter_guard meter_read meter_value mount native offer_rx offer_tx offline
        phase print_changed print_lost print_move print_restore print_tx print_verified queue
        registered reject replay reset restored result retire rollback source_begin
        source_debit source_end wait welded
    """.split()),
    "cable": frozenset("finish length length_closed length_fail pair".split()),
    "cargo": frozenset("""
        buffer claim deck delete early endplay grant grip intake interrupted map mapped motion
        notice parent_gap priority rekey release resample support weld_gap
    """.split()),
    "chest": frozenset("""
        blocked c_change e_begin e_done e_host e_recheck e_reply early_cancel early_wait
        h_change link print receipt_only relay relay_wait reopen t_begin t_done t_host t_reply
        t_return t_wait undo_failed
    """.split()),
    "night": frozenset("""
        claim damage focus lamp life offset_case offset_end offset_gate offset_run offset_sum
        offset_view scope
    """.split()),
    "perf": frozenset("fault slow frame timer parts".split()),
    "phone": frozenset("""
        api_fail audio_seen baseline callback counter_mismatch day_ack day_attempt day_audit
        day_cancel day_denied day_entry day_input day_not_local day_paired day_result
        day_start early early_rx end_call entry entry_call entry_drop fragment linked lookup
        mirror_skip mirror_stop mirror_try n_build n_phase n_reject n_rx observers reset ring
        ring_window rx_step state tx_step
    """.split()),
    "quest": frozenset("""
        catalog expired instant invoke native observer reconnect state step wire
    """.split()),
    "recycle": frozenset("""
        binding gate i7_refusal in_buffer in_candidate in_confirm in_lost in_ticket
        in_ticket_refused out_birth out_debit out_debit_refused out_discard out_origin
        out_receipt out_skipped out_spawn_refused out_wait
    """.split()),
    "save": frozenset("""
        armed c_auto c_repeat c_reply c_store c_wait cut h_base h_check h_expired h_reply
        h_send h_slot import_begin import_end restore selected slot_missing
    """.split()),
    "session": frozenset("claim ended ready_pair transition version".split()),
    "water": frozenset("deny gap loss step wx_ack wx_native wx_target".split()),
    "xp": frozenset("""
        ambiguous applied attempt balance boundary covered defer delta halt hand_fx incoming interrupted level
        no_receipt not_offered offer paired receipt skip uncertain
    """.split()),
}
