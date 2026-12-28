/**
 * The server's address wins over an older one saved on the phone. Two values go
 * the other way: a guest's address, and a change made without a connection.
 */

import { act, renderHook, waitFor } from '@testing-library/react';
import { focusManager } from '@tanstack/react-query';
import { useState } from 'react';
import type { Player } from '@rallia/shared-types';

import { useHomeLocationSync, type UnsentHomeLocation } from './homeLocationSync';

jest.mock('@rallia/shared-services', () => ({ syncHomeLocation: jest.fn() }));

import { syncHomeLocation, type HomeLocation } from '@rallia/shared-services';

const ME = 'me';
const HOME: HomeLocation = {
  postalCode: 'H2X 1Y4',
  country: 'CA',
  latitude: 45.51,
  longitude: -73.57,
};
const MOVED = { postalCode: 'H1V 0B2', country: 'CA', latitude: 45.55, longitude: -73.55 } as const;
const UNSENT: UnsentHomeLocation = {
  ...MOVED,
  playerId: ME,
  address: '1 rue Test',
  city: 'Montréal',
  province: 'QC',
};

type Row = Partial<Player> & { id: string };
const row = (location: HomeLocation | null, id = ME): Row => ({
  id,
  postal_code: location?.postalCode ?? null,
  latitude: location?.latitude ?? null,
  longitude: location?.longitude ?? null,
  address: null,
});

interface Start {
  userId?: string;
  server?: Row | null;
  phone?: HomeLocation | null;
  unsent?: UnsentHomeLocation | null;
  isOffline?: boolean;
}

/** One phone and the server's player row, wired together like in the app. */
function startApp({ userId = ME, server = null, phone = null, unsent = null, ...rest }: Start) {
  const world = { server };
  const locate = jest.fn(async () => ({ latitude: 45.55, longitude: -73.55 }));
  (syncHomeLocation as jest.Mock).mockImplementation(async (_id, location) => {
    world.server = {
      ...world.server!,
      postal_code: location.postalCode,
      latitude: location.latitude,
      longitude: location.longitude,
      address: location.address ?? null,
    };
    return { success: true };
  });

  const hook = renderHook(
    ({ isOffline }: { isOffline: boolean }) => {
      const [homeLocation, saveOnPhone] = useState<HomeLocation | null>(phone);
      const [unsentLocation, setUnsent] = useState<UnsentHomeLocation | null>(unsent);
      const [player, setPlayer] = useState(server);
      useHomeLocationSync({
        userId,
        player: player as Player | null,
        refetchPlayer: async () => setPlayer(world.server),
        isReady: true,
        homeLocation,
        unsentLocation,
        isOffline,
        locate,
        saveOnPhone: async location => saveOnPhone(location),
        markAsSent: async sent => setUnsent(current => (current === sent ? null : current)),
      });
      return { homeLocation, unsentLocation, saveOnPhone, setPlayer };
    },
    { initialProps: { isOffline: rest.isOffline ?? false } }
  );
  return { ...hook, world, locate };
}

const settle = () => act(async () => undefined);

beforeEach(() => jest.clearAllMocks());

it("takes the server's address and leaves the server alone", async () => {
  const app = startApp({ server: row(MOVED), phone: HOME });
  await waitFor(() => expect(app.result.current.homeLocation).toMatchObject(MOVED));
  expect(syncHomeLocation).not.toHaveBeenCalled();
});

it('brings the address to a new phone', async () => {
  const app = startApp({ server: row(HOME) });
  await waitFor(() => expect(app.result.current.homeLocation).toMatchObject(HOME));
});

it("sends a guest's address once their account exists", async () => {
  const app = startApp({ server: row(null), phone: HOME });
  await settle();
  expect(syncHomeLocation).toHaveBeenCalledTimes(1);
  expect(app.world.server).toMatchObject({ postal_code: HOME.postalCode, latitude: HOME.latitude });
  expect(app.result.current.homeLocation).toEqual(HOME);
});

it('keeps an address just saved while the player on screen is still the old one', async () => {
  const app = startApp({ server: row(HOME), phone: HOME });
  await settle();
  act(() => app.result.current.saveOnPhone(MOVED));
  await settle();
  expect(app.result.current.homeLocation).toEqual(MOVED);
  act(() => app.result.current.setPlayer(row(MOVED)));
  await settle();
  expect(app.result.current.homeLocation).toEqual(MOVED);
});

it('keeps a change made offline, then sends it with the street address', async () => {
  const app = startApp({ server: row(HOME), phone: MOVED, unsent: UNSENT, isOffline: true });
  await settle();
  expect(app.result.current.homeLocation).toEqual(MOVED);
  expect(syncHomeLocation).not.toHaveBeenCalled();

  app.rerender({ isOffline: false });
  await waitFor(() => expect(app.result.current.unsentLocation).toBeNull());
  expect(app.world.server).toMatchObject({ postal_code: 'H1V 0B2', address: '1 rue Test' });
  expect(app.result.current.homeLocation).toMatchObject(MOVED);
  expect(syncHomeLocation).toHaveBeenCalledTimes(1);
});

it('locates a postal code typed offline before sending it', async () => {
  const unsent = { ...UNSENT, latitude: null, longitude: null };
  const app = startApp({ server: row(HOME), phone: HOME, unsent });
  await waitFor(() => expect(app.result.current.unsentLocation).toBeNull());
  expect(app.locate).toHaveBeenCalledWith('H1V 0B2');
  expect(app.world.server).toMatchObject({ postal_code: 'H1V 0B2', latitude: 45.55 });
  expect(app.result.current.homeLocation).toMatchObject(MOVED);
});

it('keeps the change when it could not be sent, and tries again on return', async () => {
  const app = startApp({ server: row(HOME), phone: MOVED, unsent: UNSENT, isOffline: true });
  (syncHomeLocation as jest.Mock).mockResolvedValue({ success: false, offline: true });
  app.rerender({ isOffline: false });
  await settle();
  expect(syncHomeLocation).toHaveBeenCalledTimes(1);
  expect(app.result.current.unsentLocation).toEqual(UNSENT);
  expect(app.result.current.homeLocation).toEqual(MOVED);

  (syncHomeLocation as jest.Mock).mockResolvedValue({ success: true });
  act(() => {
    focusManager.setFocused(false);
    focusManager.setFocused(true);
  });
  await waitFor(() => expect(app.result.current.unsentLocation).toBeNull());
  expect(syncHomeLocation).toHaveBeenCalledTimes(2);
});

it("never sends another player's change from a shared phone", async () => {
  const app = startApp({ userId: 'someone', server: row(HOME, 'someone'), unsent: UNSENT });
  await settle();
  expect(syncHomeLocation).not.toHaveBeenCalled();
  expect(app.result.current.homeLocation).toMatchObject(HOME);
});
