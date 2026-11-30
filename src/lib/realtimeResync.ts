// Realtime delivers only signals that arrive while the socket is subscribed. A signal sent between the page's first
// read and SUBSCRIBED, or while the socket was down and rejoining, is never replayed. So every page that listens
// re-reads its data each time its channel reports SUBSCRIBED: on the first subscribe (closing the gap after the
// initial load) and on every reconnect.
export type ChannelStatus = "SUBSCRIBED" | "TIMED_OUT" | "CLOSED" | "CHANNEL_ERROR";
export function resyncOnSubscribed(reload: () => void): (status: string) => void {
  return (status) => { if (status === "SUBSCRIBED") reload(); };
}
