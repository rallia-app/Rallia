/**
 * Delete Account Edge Function
 *
 * Closes the account of the person who asks. request_account_deletion leaves
 * their events, then anonymizes the account: the games, chats and groups other
 * people share with it stay. Its files are erased right after by
 * clean-deleted-accounts.
 *
 * Body (optional): { token } from account_deletion_plan, proof that the person
 * saw what happens to their events and money. App versions that don't send it
 * are refused, as before, when an event or a payment is in progress.
 */

import { createClient } from '@supabase/supabase-js';

import { confirmationToken, deletionAnswer } from './answer.ts';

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
    const supabaseUrl = Deno.env.get('SUPABASE_URL')!;
    const supabaseServiceKey = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!;
    const token = authHeader.replace(/^Bearer\s+/i, '').trim();
    const supabaseUser = createClient(supabaseUrl, Deno.env.get('SUPABASE_ANON_KEY')!, {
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

    const body = await req.json().catch(() => null);
    const { data, error: deletionError } = await supabase.rpc('request_account_deletion', {
      p_user_id: user.id,
      p_token: confirmationToken(body),
    });
    if (deletionError) {
      console.error('Failed to delete account:', deletionError);
      return json(
        { error: `Failed to delete account: ${deletionError.message}`, code: 'delete_failed' },
        500
      );
    }

    let blockers: unknown = null;
    if (data.result === 'confirm' && !confirmationToken(body)) {
      ({ data: blockers } = await supabase.rpc('account_deletion_blockers', {
        p_user_id: user.id,
      }));
    }
    const answer = deletionAnswer(data, confirmationToken(body), blockers);
    return json(answer.body, answer.status);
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
