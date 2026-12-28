#!/usr/bin/env node
/**
 * What an admin sees of the feedback and level references a player received,
 * against a LOCAL stack.
 *
 * Creates throwaway accounts, opens the admin user page with real sessions,
 * then deletes everything it created. It also makes the two requests fail, so
 * the web server must reach Supabase through the proxy this script starts:
 *   SUPABASE_URL (the real local API), SUPABASE_KEY (publishable),
 *   SUPABASE_SERVICE_ROLE_KEY, PROXY_PORT and APP_URL, with the web server
 *   started with NEXT_PUBLIC_SUPABASE_URL=http://127.0.0.1:$PROXY_PORT.
 * Then: node apps/web/scripts/admin-user-feedback-e2e.mjs
 */
import { createServer } from 'node:http';
import { readFileSync } from 'node:fs';

import { createServerClient } from '@supabase/ssr';
import { createClient } from '@supabase/supabase-js';

const { SUPABASE_URL, SUPABASE_KEY, SUPABASE_SERVICE_ROLE_KEY, PROXY_PORT, APP_URL } = process.env;
for (const url of [SUPABASE_URL, APP_URL]) {
  if (!url || !['127.0.0.1', 'localhost'].includes(new URL(url).hostname)) {
    throw new Error('This test writes accounts: it only runs against a local stack.');
  }
}

const RUN = Date.now().toString(36);
const PASSWORD = 'Local-test-pw-123456';
const admin = createClient(SUPABASE_URL, SUPABASE_SERVICE_ROLE_KEY, {
  auth: { autoRefreshToken: false, persistSession: false },
});

let passed = 0;
const failures = [];
function check(name, ok) {
  if (ok) passed++;
  else failures.push(name);
  console.log(`  ${ok ? '✓' : '✗'} ${name}`);
}
async function must(promise) {
  const { data, error } = await promise;
  if (error) throw new Error(error.message);
  return data;
}

// Tables whose reads the proxy refuses, to stand in for a failed request.
const broken = new Set();
const proxy = createServer(async (req, res) => {
  const table = new URL(req.url, SUPABASE_URL).pathname.split('/rest/v1/')[1];
  if (broken.has(table)) {
    res.writeHead(400, { 'content-type': 'application/json' });
    return res.end('{"code":"TEST","message":"refused by the test"}');
  }
  const chunks = [];
  for await (const chunk of req) chunks.push(chunk);
  const {
    host: _host,
    connection: _connection,
    'content-length': _length,
    ...headers
  } = req.headers;
  const answer = await fetch(new URL(req.url, SUPABASE_URL), {
    method: req.method,
    headers,
    body: chunks.length ? Buffer.concat(chunks) : undefined,
  });
  const out = Object.fromEntries(answer.headers);
  delete out['content-encoding'];
  delete out['content-length'];
  delete out['transfer-encoding'];
  res.writeHead(answer.status, out);
  res.end(Buffer.from(await answer.arrayBuffer()));
});
await new Promise(resolve => proxy.listen(Number(PROXY_PORT), '127.0.0.1', resolve));

const people = {};
async function addPerson(key, { adminRole } = {}) {
  const email = `${key}.${RUN}@example.test`;
  const { user } = await must(
    admin.auth.admin.createUser({ email, password: PASSWORD, email_confirm: true })
  );
  people[key] = { id: user.id, email, name: `Zq${key}first Zq${key}last` };
  await must(
    admin.from('profile').upsert({
      id: user.id,
      email,
      first_name: `Zq${key}first`,
      last_name: `Zq${key}last`,
      display_name: `Zq${key}display`,
      birth_date: '1990-01-01',
      onboarding_completed: true,
    })
  );
  if (!adminRole) return must(admin.from('player').upsert({ id: user.id, gender: 'male' }));

  await must(admin.from('admin').insert({ id: user.id, role: adminRole }));
  const jar = new Map();
  const session = createServerClient(SUPABASE_URL, SUPABASE_KEY, {
    cookies: {
      getAll: () => [...jar].map(([name, value]) => ({ name, value })),
      setAll: list => list.forEach(({ name, value }) => jar.set(name, value)),
    },
  });
  await must(session.auth.signInWithPassword({ email, password: PASSWORD }));
  people[key].cookie = [...jar].map(([name, value]) => `${name}=${value}`).join('; ');
}

const copy = locale =>
  JSON.parse(
    readFileSync(
      new URL(`../../../packages/shared-translations/src/locales/${locale}.json`, import.meta.url)
    )
  ).admin.users.detail;

async function open(who, target, locale = 'en-US') {
  const res = await fetch(`${APP_URL}/${locale}/admin/users/${people[target].id}`, {
    headers: { cookie: people[who].cookie },
    redirect: 'manual',
  });
  const html = await res.text();
  // The page as read by a person: no scripts, tags or React comment markers.
  const text = html
    .replace(/<script[\s\S]*?<\/script>/g, ' ')
    .replace(/<!--.*?-->/g, '')
    .replace(/<[^>]+>/g, ' ')
    .replace(/&#x27;/g, "'")
    .replace(/\s+/g, ' ');
  return { status: res.status, html, text };
}

let matchId;
try {
  await addPerson('support', { adminRole: 'support' });
  await addPerson('moderator', { adminRole: 'moderator' });
  await addPerson('analyst', { adminRole: 'analyst' });
  for (const key of ['known', 'reviewer', 'referee', 'passer', 'newcomer', 'unrated']) {
    await addPerson(key);
  }

  const [score] = await must(
    admin.from('rating_score').select('id, label, rating_system!inner(sport_id)').limit(1)
  );
  const ratings = {};
  for (const key of ['known', 'newcomer']) {
    ratings[key] = await must(
      admin
        .from('player_rating_score')
        .insert({ player_id: people[key].id, rating_score_id: score.id })
        .select('id')
        .single()
    );
  }
  const match = await must(
    admin
      .from('match')
      .insert({
        created_by: people.reviewer.id,
        sport_id: score.rating_system.sport_id,
        match_date: '2026-12-01',
        start_time: '10:00',
        end_time: '11:00',
        format: 'singles',
        timezone: 'America/Toronto',
        location_type: 'tbd',
      })
      .select('id')
      .single()
  );
  matchId = match.id;
  await must(
    admin.from('match_feedback').insert({
      match_id: matchId,
      reviewer_id: people.reviewer.id,
      opponent_id: people.known.id,
      showed_up: true,
      was_late: false,
      star_rating: 4,
      comments: 'Zqcomment',
    })
  );
  for (const [referee, change] of [
    ['referee', { status: 'completed', rating_supported: true, response_message: 'Zqanswer' }],
    ['passer', { status: 'dismissed' }],
  ]) {
    const request = await must(
      admin
        .from('rating_reference_request')
        .insert({
          requester_id: people.known.id,
          referee_id: people[referee].id,
          player_rating_score_id: ratings.known.id,
          expires_at: '2027-12-31',
        })
        .select('id')
        .single()
    );
    await must(admin.from('rating_reference_request').update(change).eq('id', request.id));
  }

  for (const locale of ['en-US', 'fr-CA']) {
    const t = copy(locale);
    const { matchFeedback, rating } = t;
    console.log(`\n${locale}`);

    for (const who of ['support', 'moderator']) {
      const { status, text } = await open(who, 'known', locale);
      check(`${who} opens the page`, status === 200);
      check(
        `${who} sees the feedback and who gave it`,
        text.includes('Zqcomment') && text.includes(people.reviewer.name)
      );
      check(
        `${who} sees both references, who answered and their status`,
        text.includes('Zqanswer') &&
          text.includes(people.referee.name) &&
          text.includes(people.passer.name) &&
          Boolean(rating.refStatuses.dismissed) &&
          text.includes(rating.refStatuses.dismissed)
      );
      check(
        `${who} gets no empty or error text beside real data`,
        ![matchFeedback.empty, rating.refEmpty, t.loadError].some(s => text.includes(s))
      );
    }

    for (const [target, label] of [
      ['newcomer', 'a player with a level but nothing received'],
      ['unrated', 'a player with no level'],
    ]) {
      const { text } = await open('support', target, locale);
      check(`${label}: the feedback block says it is empty`, text.includes(matchFeedback.empty));
      check(`${label}: the references block says it is empty`, text.includes(rating.refEmpty));
      check(`${label}: no error`, !text.includes(t.loadError));
    }

    for (const [table, empty, other] of [
      ['match_feedback', matchFeedback.empty, 'Zqanswer'],
      ['rating_reference_request', rating.refEmpty, 'Zqcomment'],
    ]) {
      broken.add(table);
      const { text } = await open('support', 'known', locale);
      check(`${table} fails: its block shows an error`, text.includes(t.loadError));
      check(`${table} fails: it does not say it is empty`, !text.includes(empty));
      check(`${table} fails: the other block still shows its data`, text.includes(other));
      broken.clear();
    }

    broken.add('player_rating_score');
    const { text } = await open('support', 'known', locale);
    check(
      'the level itself fails: an error, not "no level", and the references stay',
      text.includes(t.loadError) && !text.includes(rating.noRating) && text.includes('Zqanswer')
    );
    broken.clear();
  }

  console.log('\nAn admin without the right');
  const { html } = await open('analyst', 'known');
  check(
    'an analyst gets none of it, anywhere in the answer',
    !['Zqcomment', 'Zqanswer', 'Zqreviewerfirst', 'Zqrefereefirst'].some(s => html.includes(s))
  );
} finally {
  if (matchId) await admin.from('match').delete().eq('id', matchId);
  for (const { id } of Object.values(people)) {
    await admin.from('admin').delete().eq('id', id);
    await admin.auth.admin.deleteUser(id);
  }
  proxy.closeAllConnections();
  proxy.close();
}

console.log(`\n${passed} passed, ${failures.length} failed`);
if (failures.length) process.exit(1);
