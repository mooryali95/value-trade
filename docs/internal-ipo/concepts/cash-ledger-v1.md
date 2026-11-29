# Cash concept v1 — simulated-but-real, one-switch to live

- Today: single-entry cash_ledger, admin-typed deposits, no escrow/holds, no mode, no recon. Good base: post_cash_movement locks, cents checks, execute allowlist.
- Target: double-entry ledger (ledger_accounts / ledger_journals / ledger_entries, BIGINT halalas), append-only, idempotency keys, per-account mode (simulated|live), post_journal single writer; cash_balance kept as projection during migration.
- Accounts: investor_wallet, investor_hold, offering_escrow, issuer_proceeds, fee_revenue, vat_payable, distribution_payable, suspense, rail_clearing, external_bank.
- Flows: funding via rail→suspense→wallet; IPO wallet→hold→escrow→allocation/refund→issuer (fees/VAT legs); transfer-window DvP settlement; distributions; withdrawals with maker-checker.
- PaymentRail interface: SimulatedRail now; future licensed KSA PSP/bank (virtual IBAN, SARIE, SADAD). Signed webhooks, rail_events, statements.
- Switch: institutions.money_mode; readiness checklist; 2 admins + cool-off; no switch back; simulated balances closed out, live starts at 0; "أموال تجريبية / Simulated funds" banner.
- Controls: daily recon (blocks payouts on break), maker-checker, limits, AML hooks (log-only in simulated), in-transaction audit.
- Migration order 1–12 (mode → ledger → seed → backfill → wrapper → holds → requests/rails → escrow/allocation → approvals → recon → switch → revoke direct writes).
- Risk: real client money in KSA needs licensed custody (CMA/SAMA) — real escrow at bank/PSP.
