// RECONSTRUCTED (RoomAI UX lane E)
/** Both integration probes settle on their own: a rejection of either is a typed fallback, never a spinner that stays forever. */
export async function settleProbes<S,H>(settings:PromiseLike<S>,health:PromiseLike<H>,fallbackSettings:(e:unknown)=>S,fallbackHealth:H):Promise<{settings:S;health:H}> {
 const [s,h]=await Promise.all([Promise.resolve(settings).catch(fallbackSettings),Promise.resolve(health).then((x)=>x??fallbackHealth,()=>fallbackHealth)]);
 return {settings:s,health:h};
}
