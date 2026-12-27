#!/usr/bin/env node
/**
 * What the website shows of a private game, and to whom, against a LOCAL stack.
 *
 * Creates throwaway accounts and games, opens every page, preview and route that
 * takes a game id with real sessions, then deletes everything it created.
 *
 * Needs a local Supabase and the web server pointed at it:
 *   SUPABASE_URL, SUPABASE_KEY (publishable), SUPABASE_SERVICE_ROLE_KEY,
 *   and APP_URL. Then: node apps/web/scripts/private-game-e2e.mjs
 */
import { createHash } from 'node:crypto';

import { createServerClient } from '@supabase/ssr';
import { createClient } from '@supabase/supabase-js';

const { SUPABASE_URL, SUPABASE_KEY, SUPABASE_SERVICE_ROLE_KEY, APP_URL } = process.env;
for (const url of [SUPABASE_URL, APP_URL]) {
  if (!url || !['127.0.0.1', 'localhost'].includes(new URL(url).hostname)) {
    throw new Error('This test writes accounts and games: it only runs against a local stack.');
  }
}

const PASSWORD = 'Local-test-pw-123456';
const RUN = Date.now().toString(36);
const admin = createClient(SUPABASE_URL, SUPABASE_SERVICE_ROLE_KEY, {
  auth: { autoRefreshToken: false, persistSession: false },
});

let passed = 0;
const failures = [];
function check(name, ok, detail = '') {
  if (ok) passed++;
  else failures.push(name);
  console.log(`  ${ok ? '✓' : '✗'} ${name}${ok || !detail ? '' : `: ${detail}`}`);
}
async function must(promise) {
  const { data, error } = await promise;
  if (error) throw new Error(error.message);
  return data;
}

const people = {};
async function addPerson(role) {
  const email = `${role}.${RUN}@example.test`;
  const { user } = await must(
    admin.auth.admin.createUser({ email, password: PASSWORD, email_confirm: true })
  );
  const person = { id: user.id, email, first: `Zq${role}first`, last: `Zq${role}last`, cookie: '' };
  people[role] = person;
  await must(
    admin.from('profile').upsert({
      id: user.id,
      email,
      first_name: person.first,
      last_name: person.last,
      display_name: `Zq${role}display`,
      profile_picture_url: `https://example.test/zq-${role}-picture.jpg`,
      birth_date: '1990-01-01',
      onboarding_completed: true,
    })
  );
  await must(admin.from('player').upsert({ id: user.id, gender: 'male' }));

  const jar = new Map();
  const session = createServerClient(SUPABASE_URL, SUPABASE_KEY, {
    cookies: {
      getAll: () => [...jar].map(([name, value]) => ({ name, value })),
      setAll: list => list.forEach(({ name, value }) => jar.set(name, value)),
    },
  });
  await must(session.auth.signInWithPassword({ email, password: PASSWORD }));
  person.cookie = [...jar].map(([name, value]) => `${name}=${value}`).join('; ');
  person.db = session;
}

const games = [];
async function addGame({ key, statuses, ...fields }) {
  const game = await must(
    admin
      .from('match')
      .insert({
        created_by: people.host.id,
        format: 'doubles',
        timezone: 'America/Toronto',
        join_mode: 'request',
        visible_in_groups: false,
        visible_in_communities: false,
        location_type: 'custom',
        location_name: `Zq${key}place`,
        location_address: `7412 Zq${key}street`,
        custom_latitude: 45.51237,
        custom_longitude: -73.61239,
        notes: `Zq${key}notes`,
        ...fields,
      })
      .select('id')
      .single()
  );
  games.push(game.id);
  for (const [role, status] of Object.entries(statuses ?? {})) {
    await must(
      admin
        .from('match_participant')
        .insert({ match_id: game.id, player_id: people[role].id, status })
    );
  }
  return { key, id: game.id, ...fields };
}

/** Everything about a private game that a stranger must not find in an answer. */
function secrets(game) {
  const [h, m] = game.start_time.split(':');
  const day = new Date(`${game.match_date}T12:00:00`);
  const list = [
    `Zq${game.key}place`,
    `Zq${game.key}street`,
    `Zq${game.key}notes`,
    '45.51237',
    game.match_date,
    `${h}:${m}`,
    `${Number(h) % 12}:${m}`,
    `${h} h ${m}`,
    ...['en-US', 'fr-CA'].map(l => day.toLocaleDateString(l, { month: 'short', day: 'numeric' })),
  ];
  for (const [role, p] of Object.entries(people)) {
    list.push(p.first, p.last, `Zq${role}display`, `zq-${role}-picture`);
  }
  return list;
}

async function open(path, { as, headers, ...init } = {}) {
  const res = await fetch(`${APP_URL}${path}`, {
    redirect: 'manual',
    ...init,
    headers: { ...(as ? { cookie: people[as].cookie } : {}), ...headers },
  });
  return { status: res.status, headers: res.headers, body: Buffer.from(await res.arrayBuffer()) };
}
const text = page => page.body.toString('utf8').replaceAll('\\u0026', '&');
const digest = page => createHash('sha256').update(page.body).digest('hex');
const post = (path, as, body) =>
  open(path, {
    as,
    method: 'POST',
    body: JSON.stringify(body),
    headers: { 'content-type': 'application/json' },
  });

// Every page carries all the translations, so only the visible heading counts.
const PRIVATE_WORDS = { 'en-US': 'This game is private', 'fr-CA': 'Cette partie est privée' };
const SPORT_WORDS = /tennis|pickleball/i;
// The site's own description names both sports, whatever the game.
const SITE_WORDS = /tennis (and|et|et de) pickleball/gi;

async function strangerSees(label, path, game, as, locale) {
  const page = await open(path, { as });
  // The answer may name the visitor's own account, never someone else's.
  const own = as ? [people[as].first, people[as].last, people[as].email] : [];
  const found = secrets(game).filter(s => !own.includes(s) && text(page).includes(s));
  check(
    `${label}: nothing about the game`,
    page.status === 200 && !found.length,
    `${page.status} ${found.join(', ')}`
  );
  const flight = await open(path, { as, headers: { RSC: '1' }, redirect: 'follow' });
  const inFlight = secrets(game).filter(s => !own.includes(s) && text(flight).includes(s));
  const isFlight = /x-component/.test(flight.headers.get('content-type') ?? '');
  check(
    `${label}: nothing in the page data`,
    isFlight && !inFlight.length,
    `${flight.status} ${inFlight.join(', ')}`
  );
  const head = [
    ...text(page).matchAll(/<title>.*?<\/title>|<meta[^>]*(?:og|twitter|description)[^>]*>/g),
  ].join(' ');
  check(
    `${label}: no sport in the link preview text`,
    !SPORT_WORDS.test(head.replace(SITE_WORDS, '')),
    head
  );
  if (locale)
    check(
      `${label}: says the game is private`,
      text(page).includes(`${PRIVATE_WORDS[locale]}</h1>`)
    );
  return page;
}

async function main() {
  for (const role of [
    'host',
    'mate',
    'invited',
    'asker',
    'waiting',
    'gone',
    'decliner',
    'kicked',
    'uninvited',
    'outsider',
  ]) {
    await addPerson(role);
  }
  const code = `ZQ${RUN}`.toUpperCase().slice(-10);
  await must(admin.from('profile').update({ referral_code: code }).eq('id', people.host.id));
  const sports = await must(admin.from('sport').select('id, name'));
  const sport_id = sports.find(s => s.name === 'tennis').id;
  const day = n => new Date(Date.now() + n * 86400000).toISOString().slice(0, 10);
  const statuses = {
    mate: 'joined',
    invited: 'pending',
    asker: 'requested',
    waiting: 'waitlisted',
    gone: 'left',
    decliner: 'declined',
    kicked: 'kicked',
    uninvited: 'cancelled',
  };
  const upcoming = { sport_id, match_date: day(9), start_time: '18:37:00', end_time: '19:52:00' };
  const secret = await addGame({ key: 'secret', visibility: 'private', statuses, ...upcoming });
  const played = await addGame({
    key: 'played',
    visibility: 'private',
    sport_id,
    format: 'singles',
    match_date: day(-9),
    start_time: '17:23:00',
    end_time: '18:41:00',
    statuses: { mate: 'joined' },
  });
  const shown = await addGame({ key: 'shown', visibility: 'public', statuses, ...upcoming });
  const scored = await addGame({
    key: 'scored',
    visibility: 'public',
    sport_id,
    format: 'singles',
    match_date: day(-9),
    start_time: '17:23:00',
    end_time: '18:41:00',
    statuses: { mate: 'joined' },
  });
  for (const game of [played, scored]) {
    for (const [role, team_number] of [
      ['host', 1],
      ['mate', 2],
    ]) {
      await must(
        admin
          .from('match_participant')
          .update({ team_number })
          .eq('match_id', game.id)
          .eq('player_id', people[role].id)
      );
    }
    const result = await must(
      admin
        .from('match_result')
        .insert({
          match_id: game.id,
          winning_team: 1,
          team1_score: 1,
          team2_score: 0,
          is_verified: true,
          submitted_by: people.host.id,
        })
        .select('id')
        .single()
    );
    await must(
      admin
        .from('match_set')
        .insert({ match_result_id: result.id, set_number: 1, team1_score: 6, team2_score: 3 })
    );
  }

  if (process.env.KEEP)
    console.log(
      JSON.stringify({
        secret,
        played,
        shown,
        scored,
        code,
        people: Object.fromEntries(
          Object.entries(people).map(([k, p]) => [
            k,
            { id: p.id, email: p.email, cookie: p.cookie },
          ])
        ),
      })
    );

  const invite = (game, locale) => `/${locale}/invite/${code}?type=match&id=${game.id}`;

  console.log('\nA guest with the link of a private game');
  await Promise.all(
    ['en-US', 'fr-CA'].flatMap(locale =>
      [secret, played].map(async game => {
        const at = `${game.key} ${locale}`;
        const gamePage = await strangerSees(
          `game page, ${at}`,
          `/${locale}/match/${game.id}`,
          game,
          undefined,
          locale
        );
        check(
          `game page, ${at}: links to the sign-in`,
          text(gamePage).includes(`/join/match/${game.id}"`)
        );
        await strangerSees(
          `join page, ${at}`,
          `/${locale}/join/match/${game.id}`,
          game,
          undefined,
          locale
        );
        await strangerSees(`chat page, ${at}`, `/${locale}/join/match/${game.id}/chat`, game);
        const invitePage = await strangerSees(
          `invite page, ${at}`,
          invite(game, locale),
          game,
          undefined,
          locale
        );
        check(
          `invite page, ${at}: links to the sign-in`,
          text(invitePage).includes(`/join/match/${game.id}"`)
        );
      })
    )
  );

  console.log('\nThe preview picture');
  for (const locale of ['en-US', 'fr-CA']) {
    const cardOf = async game => {
      const page = text(await open(`/${locale}/match/${game.id}`));
      const url = page.match(/property="og:image" content="([^"]+)"/)?.[1].replaceAll('&amp;', '&');
      const { pathname, search } = new URL(url);
      return [
        await open(pathname + search),
        await open(`/api/og/invite?code=${code}&locale=${locale}&type=match&id=${game.id}`),
      ];
    };
    const [a, b, open1, open2] = [
      await cardOf(secret),
      await cardOf(played),
      await cardOf(shown),
      await cardOf(scored),
    ];
    check(
      `${locale}: pictures are served`,
      [...a, ...b, ...open1, ...open2].every(c => c.status === 200 && c.body.length > 1000)
    );
    check(
      `${locale}: every private game has the same picture`,
      new Set([...a, ...b].map(digest)).size === 1
    );
    check(
      `${locale}: public games keep their own picture`,
      new Set([...a, ...open1, ...open2].map(digest)).size === 3
    );
    check(
      `${locale}: the private picture is not kept in shared caches for a day`,
      !/stale-while-revalidate=86400/.test(a[1].headers.get('cache-control') ?? '')
    );
  }

  console.log('\nSigned in, not in the game');
  for (const role of ['outsider', 'gone', 'decliner', 'kicked', 'uninvited']) {
    await strangerSees(
      `${role}, join page`,
      `/en-US/join/match/${secret.id}`,
      secret,
      role,
      'en-US'
    );
    const join = await post('/api/web-join/complete', role, { matchId: secret.id });
    check(
      `${role} is refused by the join route`,
      join.status === 404 && !secrets(secret).some(s => text(join).includes(s)),
      `${join.status}`
    );
    const rows = await must(
      admin
        .from('match_participant')
        .select('status')
        .eq('match_id', secret.id)
        .eq('player_id', people[role].id)
    );
    check(`${role} has no new place`, (rows[0]?.status ?? null) === (statuses[role] ?? null));
  }

  console.log('\nThe people of the game');
  for (const role of ['host', 'mate', 'invited', 'asker', 'waiting']) {
    const page = text(await open(`/en-US/join/match/${secret.id}`, { as: role }));
    const wanted = ['Zqsecretplace', 'Zqhostfirst', 'Zqmatefirst', 'Zqsecretnotes'];
    check(
      `${role} sees the game`,
      wanted.every(w => page.includes(w)) && !page.includes(`${PRIVATE_WORDS['en-US']}</h1>`)
    );
    const others = [
      'asker',
      'waiting',
      'gone',
      'decliner',
      'kicked',
      'uninvited',
      'invited',
    ].filter(o => o !== role);
    check(
      `${role} does not receive who was invited, refused or left`,
      !others.some(o => page.includes(people[o].first))
    );
  }
  const past = text(await open(`/en-US/join/match/${played.id}`, { as: 'mate' }));
  check('a player sees a private game already played', past.includes('Zqplayedplace'));
  const accepted = await post('/api/web-join/complete', 'invited', { matchId: secret.id });
  check(
    'an invited person accepts on the website',
    accepted.status === 200 && JSON.parse(text(accepted)).joinStatus === 'joined',
    `${accepted.status} ${text(accepted)}`
  );
  const status = await open(`/api/web-join/complete?matchId=${secret.id}`, { as: 'invited' });
  check('and is now in the game', JSON.parse(text(status)).joinStatus === 'joined');
  const left = await post('/api/web-join/leave', 'invited', { matchId: secret.id });
  check('and can leave it', left.status === 200);
  await strangerSees(
    'then, join page',
    `/en-US/join/match/${secret.id}`,
    secret,
    'invited',
    'en-US'
  );

  console.log('\nRoutes');
  const interest = async (game, email) => {
    const res = await post('/api/submit-match-interest', undefined, { matchId: game.id, email });
    const rows = await must(admin.from('match_interest').select('id').eq('email', email));
    return { status: res.status, rows: rows.length };
  };
  const privateInterest = await interest(secret, `private.${RUN}@example.test`);
  check(
    'no e-mail about a private game is asked for',
    privateInterest.status === 404 && privateInterest.rows === 0,
    JSON.stringify(privateInterest)
  );
  const publicInterest = await interest(shown, `public.${RUN}@example.test`);
  check(
    'interest in a public game still works',
    publicInterest.status === 201 && publicInterest.rows === 1,
    JSON.stringify(publicInterest)
  );
  await admin.from('match_interest').delete().like('email', `%.${RUN}@example.test`);
  for (const as of [undefined, 'outsider']) {
    const list = text(await open('/api/public-matches?limit=200', { as }));
    check(
      `the public list for ${as ?? 'a guest'} has the public game only`,
      list.includes(shown.id) && !list.includes(secret.id)
    );
  }

  console.log('\nWhat the public database key reads');
  const guest = createClient(SUPABASE_URL, SUPABASE_KEY, { auth: { persistSession: false } });
  for (const [who, db] of [
    ['a guest', guest],
    ['an outsider', people.outsider.db],
    ['someone who left', people.gone.db],
  ]) {
    for (const game of [secret, played]) {
      const reads = {
        match: db.from('match').select('*').eq('id', game.id),
        match_result: db
          .from('match_result')
          .select('*, sets:match_set(*)')
          .eq('match_id', game.id),
        match_share: db.from('match_share').select('*').eq('match_id', game.id),
        conversation: db.from('conversation').select('*').eq('match_id', game.id),
        'match_participant (others)': db
          .from('match_participant')
          .select('*')
          .eq('match_id', game.id)
          .in('player_id', [people.host.id, people.mate.id]),
      };
      for (const [table, query] of Object.entries(reads)) {
        const { data } = await query;
        check(`${who} reads nothing in ${table}, ${game.key}`, !data?.length, JSON.stringify(data));
      }
    }
  }

  console.log('\nPublic games');
  for (const as of [undefined, 'outsider']) {
    const label = as ?? 'a guest';
    const page = text(await open(`/en-US/match/${shown.id}`, { as }));
    check(
      `${label} sees the game page`,
      ['Zqshownplace', 'Zqshownnotes', 'Zqhostdisplay', '6:37'].every(w => page.includes(w))
    );
    const join = text(await open(`/en-US/join/match/${shown.id}`, { as }));
    check(
      `${label} sees the join page`,
      ['Zqshownplace', 'Zqhostfirst', 'Zqmatefirst'].every(w => join.includes(w))
    );
    check(
      `${label} does not receive who was refused or left`,
      !['gone', 'kicked', 'decliner'].some(o => join.includes(people[o].first))
    );
    const inv = text(await open(invite(shown, 'en-US'), { as }));
    check(
      `${label} sees the invite page`,
      ['Zqshownplace', 'Zqhostfirst'].every(w => inv.includes(w))
    );
  }
  const request = await post('/api/web-join/complete', 'outsider', { matchId: shown.id });
  check(
    'joining a public game still works',
    request.status === 200 && JSON.parse(text(request)).joinStatus === 'requested',
    `${request.status}`
  );
}

async function cleanUp() {
  if (process.env.KEEP) return;
  if (games.length) await admin.from('match').delete().in('id', games);
  for (const { id } of Object.values(people)) await admin.auth.admin.deleteUser(id);
}

try {
  await main();
} finally {
  await cleanUp();
}
console.log(`\n${passed} passed, ${failures.length} failed`);
process.exit(failures.length ? 1 : 0);
