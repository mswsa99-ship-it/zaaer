import { useAuth } from "./auth";
import { policiesPlacement } from "./nav";

/** Where «السياسات» lives for the signed-in person (same inputs as the route guard: role, can, canFull, page matrix). */
export function usePoliciesPlacement(): "section" | "page" | "none" {
  const { profile, can, canFull, permissions } = useAuth();
  return policiesPlacement(profile?.role, { can, canFull, pageAccess: permissions.pageAccess });
}
