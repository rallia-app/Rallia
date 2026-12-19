/**
 * Delete Account Edge Function
 *
 * Permanently deletes a user's account and all associated data.
 * Uses auth.admin.deleteUser() which cascades through ON DELETE CASCADE
 * constraints: auth.users → profile → player → all dependent tables.
 * Players with tournament or league history are anonymized instead
 * (anonymize_account), since those records are kept for other players.
 */

import { createClient } from '@supabase/supabase-js';
const corsHeaders = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers': 'Content-Type, Authorization, x-client-info, apikey',
};
const json = (body: unknown, status: number) =>
  new Response(JSON.stringify(body), {
    headers: { ...corsHeaders, 'Content-Type': 'application/json' },
    status,
  });

const DEMO_ACCOUNT_EMAIL = 'demo@rallia.ca';
Deno.serve(async req => {
  if (req.method === 'OPTIONS') {
    return new Response('ok', {
      headers: corsHeaders,
    });
  }
  try {
    // ---- Auth ----
    const authHeader = req.headers.get('Authorization');
    if (!authHeader) {
      return new Response(
        JSON.stringify({
          error: 'Missing authorization header',
        }),
        {
          headers: {
            ...corsHeaders,
            'Content-Type': 'application/json',
          },
          status: 401,
        }
      );
    }
    const supabaseUrl = Deno.env.get('SUPABASE_URL');
    const supabaseServiceKey = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY');
    const token = authHeader.replace(/^Bearer\s+/i, '').trim();
    const supabaseUser = createClient(supabaseUrl, Deno.env.get('SUPABASE_ANON_KEY'), {
      global: {
        headers: {
          Authorization: `Bearer ${token}`,
        },
      },
      auth: {
        autoRefreshToken: false,
        persistSession: false,
      },
    });
    const { data: authData, error: authError } = await supabaseUser.auth.getUser(token);
    if (authError || !authData.user) {
      return new Response(
        JSON.stringify({
          error: 'Unauthorized',
        }),
        {
          headers: {
            ...corsHeaders,
            'Content-Type': 'application/json',
          },
          status: 401,
        }
      );
    }
    const user = authData.user;
    // ---- Guard: demo account ----
    if (user.email === DEMO_ACCOUNT_EMAIL) {
      return new Response(
        JSON.stringify({
          error: 'Demo account cannot be deleted',
        }),
        {
          headers: {
            ...corsHeaders,
            'Content-Type': 'application/json',
          },
          status: 403,
        }
      );
    }
    // Service-role client for privileged operations
    const supabase = createClient(supabaseUrl, supabaseServiceKey);

    // ---- Guard: active events block; past L&T history means anonymize instead of delete ----
    const { data: blockers, error: blockersError } = await supabase.rpc(
      'account_deletion_blockers',
      { p_user_id: user.id }
    );
    if (blockersError) {
      console.error('Failed to check deletion blockers:', blockersError);
      return json({ error: 'Failed to check account records', code: 'blockers_check_failed' }, 500);
    }
    const mode: string = blockers?.mode ?? (blockers?.ok === false ? 'blocked' : 'delete');
    if (mode === 'blocked') {
      console.log('Account deletion blocked by active events:', JSON.stringify(blockers));
      return json(
        {
          error: 'Account is linked to an active tournament or league',
          code: 'lt_records',
          reason: 'active_events',
          blockers,
        },
        409
      );
    }

    // ---- Delete storage files ----
    const USER_STORAGE_BUCKETS = [
      'profile-pictures',
      'rating-proof-images',
      'rating-proof-documents',
      'rating-proof-videos',
      'feedback-screenshots',
      'report-evidence',
    ];
    for (const bucket of USER_STORAGE_BUCKETS) {
      try {
        const { data: files } = await supabase.storage.from(bucket).list(user.id);
        if (files && files.length > 0) {
          const filePaths = files.map(f => `${user.id}/${f.name}`);
          await supabase.storage.from(bucket).remove(filePaths);
        }
      } catch (storageError) {
        // Log but don't block deletion if storage cleanup fails
        console.error(`Failed to clean up ${bucket}:`, storageError);
      }
    }
    if (mode === 'anonymize') {
      const { error: anonymizeError } = await supabase.rpc('anonymize_account', {
        p_user_id: user.id,
      });
      if (anonymizeError) {
        console.error('Failed to anonymize user:', anonymizeError);
        return json(
          { error: `Failed to delete account: ${anonymizeError.message}`, code: 'delete_failed' },
          500
        );
      }
      return json({ success: true, mode: 'anonymized' }, 200);
    }

    // ---- Delete user (cascades all data) ----
    const { error: deleteError } = await supabase.auth.admin.deleteUser(user.id);
    if (deleteError) {
      console.error('Failed to delete user:', deleteError);
      return new Response(
        JSON.stringify({
          error: `Failed to delete account: ${deleteError.message}`,
          code: 'delete_failed',
        }),
        {
          headers: {
            ...corsHeaders,
            'Content-Type': 'application/json',
          },
          status: 500,
        }
      );
    }
    return new Response(
      JSON.stringify({
        success: true,
      }),
      {
        headers: {
          ...corsHeaders,
          'Content-Type': 'application/json',
        },
        status: 200,
      }
    );
  } catch (error) {
    const message = error instanceof Error ? error.message : 'Failed to delete account';
    console.error('delete-account error:', message);
    return new Response(
      JSON.stringify({
        error: message,
      }),
      {
        headers: {
          ...corsHeaders,
          'Content-Type': 'application/json',
        },
        status: 500,
      }
    );
  }
});
