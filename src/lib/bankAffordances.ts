import { individualAllows, type IndividualPermissions } from "./individualPermissions";
import { INDIVIDUAL_PERMISSION_MAP } from "./individualPermissionMap";

/**
 * The write controls of the bank page (assign, match, unmatch, reparse: EDIT since 0124; convert: EDIT since 0160, user decision 29 Nov 01:23) are an EDIT of the bank-mail capability (user decision 29 Nov 01:23, server guard 0160):
 * an individual-mode account with only «إضافة» must not be offered the button. The server stays the authority; this only stops the button looking possible.
 * Legacy accounts keep what the screen always showed (the capability decides, nothing new is hidden here).
 * The page and action come from the same table the server's fn_can_write reads (INDIVIDUAL_PERMISSION_MAP), and the capability is a sensitive grant.
 */
export function canOfferBankWrite(hasCapability: boolean, pageAccess: IndividualPermissions | undefined): boolean {
  if (!hasCapability) return false;
  if (!pageAccess || pageAccess.mode !== "individual") return true;
  const rule = INDIVIDUAL_PERMISSION_MAP["bank.manage"];
  return individualAllows(pageAccess, rule.page, rule.action) && (!rule.sensitive || pageAccess.sensitive.includes("bank.manage"));
}

/** the same rule under the name the convert control first used */
export const canOfferBankConvert = canOfferBankWrite;
