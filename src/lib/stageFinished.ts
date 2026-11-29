import { isPaymentSettled } from "./guestOpenSets";

export interface StageInput {
  status: string; identity_status: string; payment_status: string | null | undefined; has_room: boolean;
  canMoney: boolean; guestsReadable: boolean; doneN: number; missingGuests: number; guests: Array<{ verification_status: string; data_submitted: boolean }>;
}
/** When a reservation stage may fold. Read from the states the sections show and the guest lists use, never from the progress strip alone. */
export function stageFinished(i: StageInput): { identity: boolean; payment: boolean; stay: boolean } {
  return {
    // a viewer whose role cannot read the guest rows has no evidence about them, so the stage is not called finished for them
    identity: i.guestsReadable && i.doneN >= 2 && i.identity_status === "verified" && i.missingGuests === 0 && i.guests.every((g) => g.verification_status === "verified" && g.data_submitted),
    // settled is read positively from the schema's states (a null or unknown status never folds); a viewer without the money capability cannot see what is owed, so the money stage is never called finished for them (and never folds on lack of permission)
    payment: i.canMoney && i.doneN >= 1 && i.has_room && isPaymentSettled(i),
    stay: i.doneN >= 5,
  };
}

/** Can this page tell what the guest rows say? Rows on screen are evidence; an empty list is evidence only when the viewer's effective read access (canReadGuestRows) says an empty list means "none". */
export const guestsKnown = (rowCount: number, canRead: boolean) => rowCount > 0 || canRead;
