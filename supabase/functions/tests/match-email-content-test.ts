import { assert, assertEquals } from 'jsr:@std/assert@1';

import type { NotificationRecord } from '../send-notification/types.ts';

Deno.env.set('SUPABASE_URL', 'https://project.supabase.co');
Deno.env.set('GOOGLE_MAPS_API_KEY', 'test-key');
const { generateEmailHtml, isProfilePhoto, readPosition } =
  await import('../send-notification/templates/match.ts');

const PHOTO = 'https://project.supabase.co/storage/v1/object/public/profile-pictures/a.jpg';
const record = (payload: Record<string, unknown>): NotificationRecord => ({
  id: 'n',
  user_id: 'u',
  organization_id: null,
  type: 'match_invitation',
  target_id: null,
  title: 'Invitation',
  body: 'Une partie',
  payload: { matchId: 'm', matchDate: '2026-12-27', playerName: 'Alex', ...payload },
  priority: 'high',
  scheduled_at: null,
  expires_at: null,
  read_at: null,
  created_at: '2026-12-27T00:00:00Z',
  updated_at: '2026-12-27T00:00:00Z',
});
const html = (payload: Record<string, unknown>) =>
  generateEmailHtml(record(payload), 'fr-CA', 'https://www.rallia.ca');

Deno.test('a game e-mail keeps the photo of a Google account', () => {
  for (const url of [
    'https://lh3.googleusercontent.com/a/ACg8ocExample=s96-c',
    'https://lh3.googleusercontent.com/a-/ALV-UjExample=s96-c',
  ]) {
    assert(isProfilePhoto(url), url);
    assert(html({ playerAvatarUrl: url }).includes(`src="${url}"`), url);
  }
});

Deno.test('a game e-mail shows no photo from anywhere else', () => {
  assert(html({ playerAvatarUrl: PHOTO }).includes(PHOTO));
  for (const url of [
    'https://elsewhere.example/a.png',
    'https://project.supabase.co.elsewhere.example/storage/v1/object/public/a.png',
    'https://project.supabase.co/auth/v1/verify?x=/storage/v1/object/public/a.png',
    'http://lh3.googleusercontent.com/a/photo',
    'https://lh3.googleusercontent.com:8443/a/photo',
    'https://user@lh3.googleusercontent.com/a/photo',
    'https://lh4.googleusercontent.com/a/photo',
    'https://googleusercontent.com/a/photo',
    'https://x.lh3.googleusercontent.com/a/photo',
    'https://lh3.googleusercontent.com.elsewhere.example/a/photo',
    'https://elsewhere.example/lh3.googleusercontent.com/a/photo',
    'https://lh3.googleusercontent.com/d/photo',
    'https://lh3.googleusercontent.com/a/../d/photo',
    'https://lh3.googleusercontent.com/a/',
    'javascript:alert(1)',
    'not an address',
    { href: PHOTO },
    42,
  ]) {
    assertEquals(isProfilePhoto(url), false, String(url));
    assert(!html({ playerAvatarUrl: url }).includes('border-radius: 50%'), String(url));
  }
});

Deno.test('a game e-mail draws a map only for a real position', () => {
  const drawn = html({ latitude: 45.5, longitude: '-73.6' });
  assert(drawn.includes('center=45.5,-73.6') && drawn.includes('maps?q=45.5,-73.6'));
  for (const [lat, lng] of [
    ['45"><b>x</b>', -73],
    [45, '-73&x=1'],
    [91, 0.1],
    [45, 181],
    ['', ''],
    [{}, []],
    [undefined, undefined],
  ]) {
    assertEquals(readPosition(lat, lng), null);
    assert(!html({ latitude: lat, longitude: lng }).includes('staticmap'));
  }
});

Deno.test('nothing in the payload becomes a link or a tag', () => {
  const text = '"><a href="https://elsewhere.example">x</a>';
  const payload = Object.fromEntries(
    'matchId sportName matchDate startTime locationName locationAddress playerName playerAvatarUrl latitude longitude tournamentId leagueId'
      .split(' ')
      .map(key => [key, text])
  );
  assert(!html(payload).includes('<a href="https://elsewhere.example"'));
});
