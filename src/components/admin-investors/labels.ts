import type { Key } from "@/lib/i18n";
import type { PendingActivation } from "@/lib/admin/investors.functions";

/** Cash-ledger entry kind -> i18n key (moved verbatim, LFS-1). */
export const KIND_LABEL: Record<string, Key> = {
  deposit: "cashKindDeposit",
  withdrawal: "cashKindWithdrawal",
  order_buy: "cashKindOrderBuy",
  order_sell: "cashKindOrderSell",
  adjustment: "cashKindAdjustment",
};

/** Pending-activation source -> i18n key (moved verbatim, LFS-1). */
export const SOURCE_KEY: Record<PendingActivation["source"], Key> = {
  investor_request: "r_invSourceInvestorRequest",
  invited_no_account: "r_invSourceInvitedNoAccount",
  no_role: "r_invSourceNoRole",
  no_role_never_signed_in: "fx3_srcNoRoleNeverSignedIn",
};
