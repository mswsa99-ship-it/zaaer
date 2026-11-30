/** Where a reception conversation id is remembered: hotel + branch, never the branch alone and never an unscoped fallback.
 *  hotel: the entered hotel (operator), else the signed-in staff's hotel, else the guest link's own scope. */
export function receptionHotelScope(a: { operatorHotel: string | null; staffOrganization: string | null | undefined; guestScope: string }): string {
  return a.operatorHotel ?? a.staffOrganization ?? "guest:" + a.guestScope;
}
export function receptionKeys(hotel: string, branchId: string | null): { scope: string; conv: string; at: string } {
  const scope = `${hotel}:${branchId ?? "none"}`;
  return { scope, conv: `reception_conversation_id:${scope}`, at: `reception_conversation_at:${scope}` };
}
