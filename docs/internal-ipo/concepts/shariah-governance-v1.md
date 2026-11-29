# Shariah governance concept v1 — optional per institution

- Today: rulings keyed by symbol only; global shariah_board role; review_submission fuses listing + halal ruling; hard couplings C1–C6 (review, listing gate, order/match buy-block, mass-cancel, open RLS).
- Config: institution_shariah_settings (mode disabled|optional|mandatory, panel size/quorum/decision rule, AAOIFI SS21 thresholds, rescreen interval, SLA, trading_effect). Per offering shariah_required (no opt-out after approval). Single shariah_gate(brand_id) used by all couplings.
- Board: shariah_scholars, qualifications (verified), expertise by asset class, availability, COI declarations, shariah_boards + members.
- Nomination: issuer selects from roster (confirmed by secretary), auto-nominate (filters: active, COI, load, availability; score: expertise, load, rotation, repeat-pairing; independent majority, expert chair), admin override with maker-checker. Quorum, reserve on recusal, SLA reminders/escalation.
- Lifecycle: shariah_reviews -> votes (with AR/EN reasoning) -> versioned insert-only shariah_rulings (fatwa, dissent, purification ratio, screening snapshot, valid_until, signed PDF) + conditions. Rescreen job; auto proposes, scholars decide. Non-compliance: block buys/subscriptions, keep sells; purification notices.
- Split review_submission into compliance review + record_shariah_ruling.
- Pages: admin settings/roster/assignments; scholar inbox/review/profile; chair panel; issuer toggle & selection; per-institution rulings register; badges incl. "Not screened".
- Migrations 1–10, backfill default institution mandatory to preserve behavior. Anchors: AAOIFI GS-1..3, GS-10/11, SS-21, IFSB-10.
