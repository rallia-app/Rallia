/**
 * Keeps the home location saved on the phone and the one on the player row in
 * agreement. The server is the reference: it may have been changed from another
 * phone. The phone's own value only goes up when the server has none (a guest
 * who just created an account) or when it is a change that could not be sent.
 */

import { useEffect, useRef, useState } from 'react';
import { focusManager } from '@tanstack/react-query';
import { syncHomeLocation, type HomeLocation } from '@rallia/shared-services';
import type { Player } from '@rallia/shared-types';
import { detectPostalCodeCountry } from '@rallia/shared-utils';

type ServerHomeLocation = Pick<Player, 'postal_code' | 'latitude' | 'longitude'>;

/** A change the player made while the server was out of reach. */
export interface UnsentHomeLocation {
  playerId: string;
  postalCode: string;
  country: HomeLocation['country'];
  /** Null when the postal code could not be located without a connection. */
  latitude: number | null;
  longitude: number | null;
  address: string | null;
  city: string | null;
  province: string | null;
}

/** Which copy to follow: the server's, the phone's, or neither when nothing has to move. */
export function chooseHomeLocation(
  phone: HomeLocation | null,
  server: ServerHomeLocation
): 'server' | 'phone' | null {
  if (!server.postal_code) return phone ? 'phone' : null;
  if (server.latitude == null || server.longitude == null) {
    return phone?.postalCode === server.postal_code ? 'phone' : null;
  }
  const isSame =
    phone?.postalCode === server.postal_code &&
    phone.latitude === server.latitude &&
    phone.longitude === server.longitude;
  return isSame ? null : 'server';
}

interface UseHomeLocationSyncOptions {
  userId: string | undefined;
  player: Player | null;
  refetchPlayer: () => Promise<void>;
  /** False until the values below have been read from the phone's storage. */
  isReady: boolean;
  homeLocation: HomeLocation | null;
  unsentLocation: UnsentHomeLocation | null;
  isOffline: boolean;
  /** Finds the coordinates of a postal code, null when it cannot. */
  locate: (postalCode: string) => Promise<Pick<HomeLocation, 'latitude' | 'longitude'> | null>;
  saveOnPhone: (location: HomeLocation & { formattedAddress: string }) => Promise<void>;
  /** Forgets this change, unless a newer one took its place. */
  markAsSent: (sent: UnsentHomeLocation) => Promise<void>;
}

export function useHomeLocationSync(options: UseHomeLocationSyncOptions): void {
  const { userId, player, isReady, homeLocation, unsentLocation, isOffline } = options;
  const optionsRef = useRef(options);
  useEffect(() => {
    optionsRef.current = options;
  });

  const isSendingRef = useRef(false);
  const [round, setRound] = useState(0);
  const unsent = unsentLocation?.playerId === userId ? unsentLocation : null;

  useEffect(() => {
    if (!unsent || isOffline || isSendingRef.current) return;

    const send = async () => {
      const { locate, saveOnPhone, markAsSent, refetchPlayer } = optionsRef.current;
      const { playerId, latitude, longitude, ...rest } = unsent;
      const coordinates =
        latitude != null && longitude != null
          ? { latitude, longitude }
          : await locate(unsent.postalCode);
      if (!coordinates) return;

      const location = {
        ...rest,
        latitude: coordinates.latitude,
        longitude: coordinates.longitude,
      };
      const result = await syncHomeLocation(playerId, location);
      if (!result.success) return;

      const { postalCode, country, address } = rest;
      await saveOnPhone({
        postalCode,
        country,
        ...coordinates,
        formattedAddress: address || postalCode,
      });
      // Before forgetting the change, or the old server copy would come back.
      await refetchPlayer();
      await markAsSent(unsent);
    };

    isSendingRef.current = true;
    void send()
      .catch(() => undefined)
      .then(() => {
        isSendingRef.current = false;
        // Changed again in the meantime: send that one too.
        const latest = optionsRef.current.unsentLocation;
        if (latest && latest !== unsent) setRound(round => round + 1);
      });
  }, [unsent, isOffline, round]);

  // A phone can be connected without reaching the server: try again on return.
  useEffect(() => {
    if (!unsent) return;
    return focusManager.subscribe(isFocused => {
      if (isFocused) setRound(round => round + 1);
    });
  }, [unsent]);

  const hasUnsent = !!unsent;
  const hasHomeLocation = !!homeLocation;

  // Not on every homeLocation change: the phone is updated just before the
  // player is read again, and the outdated player would undo it.
  useEffect(() => {
    if (!isReady || hasUnsent || !userId || player?.id !== userId) return;

    const { homeLocation: phone, saveOnPhone } = optionsRef.current;
    const choice = chooseHomeLocation(phone, player);

    if (choice === 'phone' && phone) {
      const { postalCode, country, latitude, longitude } = phone;
      void syncHomeLocation(userId, { postalCode, country, latitude, longitude });
    }
    if (choice === 'server') {
      void saveOnPhone({
        postalCode: player.postal_code!,
        country: detectPostalCodeCountry(player.postal_code!) ?? 'CA',
        latitude: player.latitude!,
        longitude: player.longitude!,
        formattedAddress: player.address || player.postal_code!,
      }).catch(() => undefined);
    }
  }, [isReady, hasUnsent, hasHomeLocation, userId, player]);
}
