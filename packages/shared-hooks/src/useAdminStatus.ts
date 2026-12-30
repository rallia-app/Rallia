/**
 * useAdminStatus Hook
 *
 * Provides admin status and role information for the current authenticated user.
 * Checks the `admin` table in Supabase to determine if user has admin privileges.
 *
 * What each role may do is one list: `adminCan(role, right)` from @rallia/shared-utils.
 *
 * @example
 * ```tsx
 * const { isAdmin, role, loading } = useAdminStatus();
 *
 * if (loading) return <Spinner />;
 *
 * if (isAdmin) {
 *   return <AdminPanel role={role} />;
 * }
 * ```
 */

import { useState, useEffect, useCallback, useMemo } from 'react';
import { supabase as sharedSupabase } from '@rallia/shared-services';
import type { SupabaseClient } from '@supabase/supabase-js';

// =============================================================================
// TYPES
// =============================================================================

/** Admin role types matching the database enum */
export type AdminRole = 'super_admin' | 'moderator' | 'support' | 'analyst';

/** Admin status return type */
export interface AdminStatus {
  /** Whether the user is an admin */
  isAdmin: boolean;
  /** The admin's ID (same as user ID), null if not an admin */
  adminId: string | null;
  /** The user's admin role, null if not an admin */
  role: AdminRole | null;
  /** Loading state */
  loading: boolean;
  /** Error state */
  error: Error | null;
  /** Refetch admin status */
  refetch: () => Promise<void>;
}

/** Options for the useAdminStatus hook */
export interface UseAdminStatusOptions {
  /** Custom Supabase client (for SSR or testing) */
  // eslint-disable-next-line @typescript-eslint/no-explicit-any
  client?: SupabaseClient<any, any, any>;
  /** User ID to check. If not provided, checks current authenticated user */
  userId?: string;
}

// =============================================================================
// MODULE-LEVEL CACHE
// =============================================================================

/**
 * Admin status barely changes, but this hook is mounted on Home, Community,
 * Tournaments, Leagues, Settings, header buttons and more — the previous
 * implementation re-ran a network `auth.getUser()` plus an `admin` select on
 * EVERY mount, which head-of-line-blocked the auth lock during navigation.
 * A module-level cache (5 min TTL, in-flight dedup) means one cheap fetch
 * shared by every mount, with no QueryClientProvider requirement so the hook
 * keeps working in the web admin views.
 */

interface AdminStatusData {
  adminId: string | null;
  role: AdminRole | null;
}

const NOT_ADMIN: AdminStatusData = { adminId: null, role: null };
const ADMIN_STATUS_TTL_MS = 5 * 60 * 1000;

const adminStatusCache = new Map<string, { data: AdminStatusData; fetchedAt: number }>();
const adminStatusInflight = new Map<string, Promise<AdminStatusData>>();
const adminStatusSubscribers = new Set<() => void>();

function notifyAdminStatusSubscribers() {
  adminStatusSubscribers.forEach(fn => fn());
}

/** Exposed for tests and for auth flows that must force a fresh check. */
export function clearAdminStatusCache() {
  adminStatusCache.clear();
  notifyAdminStatusSubscribers();
}

async function fetchAdminStatusData(
  // eslint-disable-next-line @typescript-eslint/no-explicit-any
  client: SupabaseClient<any, any, any>,
  userId: string | undefined
): Promise<AdminStatusData> {
  let targetUserId = userId;

  if (!targetUserId) {
    // Local session read (memory/storage) — deliberately NOT the network
    // round-trip of auth.getUser(); the admin table lookup below is what
    // actually authorizes anything, and RLS re-validates server-side.
    const {
      data: { session },
    } = await client.auth.getSession();

    if (!session?.user) {
      return NOT_ADMIN;
    }

    targetUserId = session.user.id;
  }

  const { data: adminData, error: adminError } = await client
    .from('admin')
    .select('role')
    .eq('id', targetUserId)
    .maybeSingle();

  if (adminError) {
    throw new Error(adminError.message);
  }

  if (!adminData) {
    return NOT_ADMIN;
  }

  return { adminId: targetUserId, role: adminData.role as AdminRole };
}

function loadAdminStatus(
  // eslint-disable-next-line @typescript-eslint/no-explicit-any
  client: SupabaseClient<any, any, any>,
  userId: string | undefined,
  force: boolean
): Promise<AdminStatusData> {
  const key = userId ?? 'self';

  if (!force) {
    const cached = adminStatusCache.get(key);
    if (cached && Date.now() - cached.fetchedAt < ADMIN_STATUS_TTL_MS) {
      return Promise.resolve(cached.data);
    }
    const inflight = adminStatusInflight.get(key);
    if (inflight) {
      return inflight;
    }
  }

  const promise = fetchAdminStatusData(client, userId)
    .then(data => {
      adminStatusCache.set(key, { data, fetchedAt: Date.now() });
      adminStatusInflight.delete(key);
      notifyAdminStatusSubscribers();
      return data;
    })
    .catch(err => {
      adminStatusInflight.delete(key);
      throw err;
    });

  adminStatusInflight.set(key, promise);
  return promise;
}

/** Internal seams exposed for unit tests only — not part of the public API. */
export const __adminStatusInternals = {
  loadAdminStatus,
  fetchAdminStatusData,
  cache: adminStatusCache,
  inflight: adminStatusInflight,
};

// =============================================================================
// HOOK
// =============================================================================

/**
 * Hook to check admin status and role for current or specified user.
 *
 * @param options - Configuration options
 * @returns Admin status object with role and loading state
 */
export function useAdminStatus(options?: UseAdminStatusOptions): AdminStatus {
  const supabase = useMemo(() => options?.client ?? sharedSupabase, [options?.client]);
  const cacheKey = options?.userId ?? 'self';

  const cachedEntry = adminStatusCache.get(cacheKey);
  const isCacheFresh = !!cachedEntry && Date.now() - cachedEntry.fetchedAt < ADMIN_STATUS_TTL_MS;

  const [data, setData] = useState<AdminStatusData | null>(isCacheFresh ? cachedEntry.data : null);
  const [loading, setLoading] = useState(!isCacheFresh);
  const [error, setError] = useState<Error | null>(null);

  const fetchAdminStatus = useCallback(
    async (force = true) => {
      try {
        const result = await loadAdminStatus(supabase, options?.userId, force);
        setData(result);
        setError(null);
      } catch (err) {
        console.error('Error fetching admin status:', err);
        setError(err as Error);
        setData(NOT_ADMIN);
      } finally {
        setLoading(false);
      }
    },
    [supabase, options?.userId]
  );

  // Initial fetch (cache/in-flight dedup makes this a no-op when fresh) and
  // subscription so every mounted instance reflects cache updates.
  useEffect(() => {
    void fetchAdminStatus(false);

    const onCacheChange = () => {
      const entry = adminStatusCache.get(cacheKey);
      if (entry) {
        setData(entry.data);
        setLoading(false);
      } else {
        // Cache was cleared (auth transition) — refetch.
        void fetchAdminStatus(false);
      }
    };
    adminStatusSubscribers.add(onCacheChange);
    return () => {
      adminStatusSubscribers.delete(onCacheChange);
    };
  }, [fetchAdminStatus, cacheKey]);

  // Listen for auth state changes to refetch
  useEffect(() => {
    const {
      data: { subscription },
    } = supabase.auth.onAuthStateChange(event => {
      if (event === 'SIGNED_IN') {
        // Drop the stale entry, then load un-forced so the in-flight dedup
        // collapses the N mounted instances into a single admin query.
        adminStatusCache.delete(cacheKey);
        void fetchAdminStatus(false);
      } else if (event === 'SIGNED_OUT') {
        adminStatusCache.set(cacheKey, { data: NOT_ADMIN, fetchedAt: Date.now() });
        setData(NOT_ADMIN);
        setError(null);
        setLoading(false);
        notifyAdminStatusSubscribers();
      }
    });

    return () => {
      subscription.unsubscribe();
    };
  }, [supabase, fetchAdminStatus, cacheKey]);

  const refetch = useCallback(async () => {
    await fetchAdminStatus(true);
  }, [fetchAdminStatus]);

  return useMemo(
    () => ({
      isAdmin: !!data?.adminId,
      adminId: data?.adminId ?? null,
      role: data?.role ?? null,
      loading,
      error,
      refetch,
    }),
    [data, loading, error, refetch]
  );
}

export default useAdminStatus;
