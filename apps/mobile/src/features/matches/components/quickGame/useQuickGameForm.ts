/**
 * useQuickGameForm - state and submit for the quick game form, shared by the
 * community quick-game sheet and the onboarding first-game step.
 *
 * It asks only for what a reader cannot guess (day, time, how long, singles
 * or doubles, optionally a court). The sport comes from the community or the
 * player's current one; duration from their sport preferences. The game is
 * public and request-to-join: the host approves each player.
 */

import { useCallback, useMemo, useState } from 'react';
import { Alert, Platform } from 'react-native';
import {
  selectionHaptic,
  successHaptic,
  warningHaptic,
  formatIntuitiveDateInTimezone,
} from '@rallia/shared-utils';
import {
  DEFAULT_FACILITY_FILTERS,
  useCreateQuickMatch,
  useFacilitySearch,
  useFavoriteFacilities,
  usePlayerSports,
} from '@rallia/shared-hooks';
import type { Match, MatchDurationEnum, MatchTypeEnum } from '@rallia/shared-types';

import * as Analytics from '#/services/analytics';
import { useAuth, useEffectiveLocation, useTranslation } from '#/hooks';
import { useSport } from '#/context';
import { formatTimeOfDay } from '#/utils/dateFormatting';

/** How many days ahead the day strip offers before the date picker takes over. */
const DAY_CHIP_COUNT = 7;
/** Offered durations. 'custom' stays in the full wizard; this flow is a chip row. */
export const QUICK_GAME_DURATIONS = ['30', '60', '90', '120'] as const;
/** Courts offered as chips before the list would stop being scannable. */
const FACILITY_CHIP_LIMIT = 6;
/** The hours a game realistically starts at. Anything else goes via the picker. */
const FIRST_HOUR = 6;
const LAST_HOUR = 22;

/** The slice of a facility the form needs: chip label + the zone to stamp. */
export type QuickFacility = { id: string; name: string; timezone: string | null };

const pad = (n: number) => String(n).padStart(2, '0');

const localDateKey = (d: Date): string =>
  `${d.getFullYear()}-${pad(d.getMonth() + 1)}-${pad(d.getDate())}`;

export const startOfToday = (): Date => {
  const d = new Date();
  d.setHours(0, 0, 0, 0);
  return d;
};

/** Next half-hour boundary, so the default time is always still bookable. */
const nextHalfHour = (): { dateKey: string; time: string } => {
  const d = new Date();
  d.setSeconds(0, 0);
  d.setMinutes(d.getMinutes() > 30 ? 60 : 30);
  return { dateKey: localDateKey(d), time: `${pad(d.getHours())}:${pad(d.getMinutes())}` };
};

const addMinutes = (time: string, minutes: number): string => {
  const [h, m] = time.split(':').map(Number);
  const total = h * 60 + m + minutes;
  return `${pad(Math.floor(total / 60) % 24)}:${pad(total % 60)}`;
};

const durationMinutes = (duration: MatchDurationEnum, custom?: number | null): number => {
  if (duration === 'custom') return custom && custom > 0 ? custom : 60;
  const parsed = parseInt(duration, 10);
  return Number.isFinite(parsed) ? parsed : 60;
};

export interface QuickGameCreated {
  match: Match;
  sportName: string;
  dateKey: string;
  startTime: string;
  timezone: string;
}

export interface UseQuickGameFormOptions {
  source: Analytics.QuickGameSource;
  /** Community chat refreshed after creation (the trigger posts the card there). */
  conversationId?: string;
  /** The community the game is posted from, when there is one. */
  networkId?: string | null;
  /** Community's sport when it is single-sport; pins the game to it. */
  networkSportId?: string | null;
  onCreated: (created: QuickGameCreated) => void | Promise<void>;
}

export function useQuickGameForm({
  source,
  conversationId,
  networkId = null,
  networkSportId = null,
  onCreated,
}: UseQuickGameFormOptions) {
  const { t, locale } = useTranslation();
  const { session } = useAuth();
  const { selectedSport, userSports } = useSport();
  const playerId = session?.user?.id;

  const timezone = useMemo(() => Intl.DateTimeFormat().resolvedOptions().timeZone || 'UTC', []);

  // A sport-scoped community pins the game to its sport; elsewhere the player's
  // current sport is the default, and they can switch if they play more than one.
  const pinnedSport = useMemo(
    () => (networkSportId ? (userSports.find(sp => sp.id === networkSportId) ?? null) : null),
    [networkSportId, userSports]
  );
  const [chosenSportId, setChosenSportId] = useState<string | null>(null);
  const sportId = networkSportId ?? chosenSportId ?? selectedSport?.id ?? null;
  const sport = useMemo(
    () => userSports.find(sp => sp.id === sportId) ?? pinnedSport ?? selectedSport,
    [userSports, sportId, pinnedSport, selectedSport]
  );
  const canPickSport = !networkSportId && userSports.length > 1;

  const initial = useMemo(() => nextHalfHour(), []);
  const [dateKey, setDateKey] = useState(initial.dateKey);
  const [startTime, setStartTime] = useState(initial.time);
  const [format, setFormat] = useState<'singles' | 'doubles'>('singles');
  /** null = the place is TBD, the default. The whole facility is held, not just
   *  its id: the ranked list re-queries on every day/time change, and a pick
   *  must survive dropping out of it. */
  const [selectedFacility, setSelectedFacility] = useState<QuickFacility | null>(null);
  const [showDatePicker, setShowDatePicker] = useState(false);
  const [showTimePicker, setShowTimePicker] = useState(false);
  const [submitting, setSubmitting] = useState(false);

  // Duration is the player's own preference for this sport, then theirs to change.
  const { playerSports } = usePlayerSports(playerId);
  const preference = useMemo(
    () => playerSports.find(ps => ps.sport_id === sportId) ?? null,
    [playerSports, sportId]
  );
  const preferredDuration = (preference?.preferred_match_duration ?? '60') as MatchDurationEnum;
  const [duration, setDuration] = useState<MatchDurationEnum | null>(null);
  const effectiveDuration = duration ?? preferredDuration;
  const minutes = durationMinutes(effectiveDuration);
  // Always open to both: a game posted as "competitive" tells half the
  // audience it isn't for them, the opposite of an open recruitment post.
  const playerExpectation: MatchTypeEnum = 'both';

  const { location } = useEffectiveLocation();

  // A first-time player gets a stable list: their favorites, then the closest
  // courts. Elsewhere, courts with a free slot at the picked hour lead.
  const favoritesFirst = source === 'onboarding';
  const selectedHour = useMemo(() => Number(startTime.split(':')[0]), [startTime]);
  const searchFilters = useMemo(
    () =>
      favoritesFirst
        ? DEFAULT_FACILITY_FILTERS
        : {
            ...DEFAULT_FACILITY_FILTERS,
            hasOpenSlots: true,
            slotDate: dateKey,
            hourRange: { minHour: selectedHour, maxHour: selectedHour },
          },
    [favoritesFirst, dateKey, selectedHour]
  );
  const { facilities: searchedFacilities } = useFacilitySearch({
    sportIds: sportId ? [sportId] : undefined,
    latitude: location?.latitude,
    longitude: location?.longitude,
    searchQuery: '',
    filters: searchFilters,
    playerId,
    pageSize: FACILITY_CHIP_LIMIT,
    enabled: !!location && !!sportId,
  });

  // Their own courts: what most players mean by "where I play", many of them
  // parks with no bookable inventory at all.
  const { favorites, loading: favoritesLoading } = useFavoriteFacilities(playerId ?? null, sportId);

  const facilityOptions = useMemo(() => {
    const favoriteOptions: QuickFacility[] = favorites.map(fav => ({
      id: fav.facilityId,
      name: fav.facility.name,
      timezone: fav.facility.timezone ?? null,
    }));
    // Held back until favorites land, so the chips never reshuffle under a finger.
    const searchedOptions: QuickFacility[] =
      favoritesFirst && favoritesLoading
        ? []
        : searchedFacilities.map(f => ({
            id: f.id,
            name: f.name,
            timezone: f.timezone ?? null,
          }));

    const ranked = favoritesFirst
      ? [...favoriteOptions, ...searchedOptions]
      : [...(selectedFacility ? [selectedFacility] : []), ...searchedOptions, ...favoriteOptions];
    const seen = new Set<string>();
    const out = ranked
      .filter(option => {
        if (seen.has(option.id)) return false;
        seen.add(option.id);
        return true;
      })
      .slice(0, FACILITY_CHIP_LIMIT);

    // The player's own pick always renders.
    if (selectedFacility && !out.some(option => option.id === selectedFacility.id)) {
      return [selectedFacility, ...out].slice(0, FACILITY_CHIP_LIMIT);
    }
    return out;
  }, [favoritesFirst, favoritesLoading, selectedFacility, searchedFacilities, favorites]);

  const dayOptions = useMemo(() => {
    const base0 = startOfToday();
    return Array.from({ length: DAY_CHIP_COUNT }, (_, i) => {
      const d = new Date(base0);
      d.setDate(d.getDate() + i);
      const key = localDateKey(d);
      const intuitive = formatIntuitiveDateInTimezone(key, timezone, locale);
      return {
        key,
        label: intuitive.translationKey ? t(intuitive.translationKey) : intuitive.label,
      };
    });
  }, [timezone, locale, t]);

  const labelForTime = useCallback(
    (value: string) => {
      const [h, m] = value.split(':').map(Number);
      const d = new Date();
      d.setHours(h, m, 0, 0);
      return formatTimeOfDay(d, locale);
    },
    [locale]
  );

  // Today's strip starts at the next usable hour. The chosen time is always
  // present, even off-grid, so the strip never reads as nothing selected.
  const hourOptions = useMemo(() => {
    const isToday = dateKey === localDateKey(new Date());
    const earliest = isToday ? new Date().getHours() + 1 : FIRST_HOUR;
    const from = Math.max(FIRST_HOUR, earliest);
    const values = new Set<string>();
    for (let hour = from; hour <= LAST_HOUR; hour++) values.add(`${pad(hour)}:00`);
    values.add(startTime);
    return [...values].sort().map(value => ({ value, label: labelForTime(value) }));
  }, [dateKey, startTime, labelForTime]);

  const timeValue = useMemo(() => {
    const [h, m] = startTime.split(':').map(Number);
    const d = new Date();
    d.setHours(h, m, 0, 0);
    return d;
  }, [startTime]);

  const dateValue = useMemo(() => {
    const [y, m, d] = dateKey.split('-').map(Number);
    return new Date(y, m - 1, d);
  }, [dateKey]);

  const endTime = addMinutes(startTime, minutes);

  // Only what the player did NOT choose.
  const summary = useMemo(
    () =>
      [
        t('quickGame.summary.anyStyle'),
        t('quickGame.summary.anyRating'),
        t('quickGame.summary.anyGender'),
        t('quickGame.summary.youApprove'),
      ].join(' · '),
    [t]
  );

  // Moving the game onto today can strand the time in the past; pull it forward.
  const selectDay = useCallback(
    (key: string) => {
      void selectionHaptic();
      setDateKey(key);
      const [y, mo, d] = key.split('-').map(Number);
      const [h, m] = startTime.split(':').map(Number);
      if (new Date(y, mo - 1, d, h, m).getTime() <= Date.now()) {
        setStartTime(nextHalfHour().time);
      }
    },
    [startTime]
  );

  const selectHour = useCallback((value: string) => {
    void selectionHaptic();
    setStartTime(value);
  }, []);

  const changeDate = useCallback((_: unknown, picked?: Date) => {
    if (Platform.OS === 'android') setShowDatePicker(false);
    if (picked) setDateKey(localDateKey(picked));
  }, []);

  const changeTime = useCallback((_: unknown, picked?: Date) => {
    if (Platform.OS === 'android') setShowTimePicker(false);
    if (picked) setStartTime(`${pad(picked.getHours())}:${pad(picked.getMinutes())}`);
  }, []);

  const createQuickMatch = useCreateQuickMatch();

  const submit = useCallback(() => {
    if (!playerId || !sportId || submitting) return;

    // The strip hides past hours, but the picker does not: a game in the past
    // can never fill, so refuse it.
    const [h, m] = startTime.split(':').map(Number);
    const [y, mo, d] = dateKey.split('-').map(Number);
    if (new Date(y, mo - 1, d, h, m).getTime() <= Date.now()) {
      void warningHaptic();
      const next = nextHalfHour();
      setDateKey(next.dateKey);
      setStartTime(next.time);
      // Toasts render behind a sheet, so in-sheet errors use Alert.
      Alert.alert(t('quickGame.error.pastTitle'), t('quickGame.error.pastBody'));
      return;
    }

    const gameTimezone = selectedFacility?.timezone ?? timezone;
    setSubmitting(true);
    // Promise chaining rather than try/catch: React Compiler bails on try.
    void createQuickMatch
      .mutateAsync({
        conversationId,
        match: {
          sportId,
          createdBy: playerId,
          matchDate: dateKey,
          startTime,
          endTime,
          // The wall-clock picked is the COURT's local time.
          timezone: gameTimezone,
          format,
          playerExpectation,
          duration: effectiveDuration,
          locationType: selectedFacility ? 'facility' : 'tbd',
          facilityId: selectedFacility?.id,
          isCourtFree: true,
          costSplitType: 'equal',
          // No filters: an open post should not quietly exclude anyone.
          preferredOpponentGender: 'any',
          minRatingScoreId: undefined,
          visibility: 'public',
          visibleInGroups: true,
          visibleInCommunities: true,
          joinMode: 'request',
          // Where it was posted from; for admins the card goes only there.
          originNetworkId: networkId ?? undefined,
        },
      })
      .then(async match => {
        Analytics.quickGameCreated({
          match_id: match.id,
          sport_id: sportId,
          sport_name: sport?.name ?? 'unknown',
          format,
          network_scoped_sport: !!networkSportId,
          has_facility: !!selectedFacility,
          days_ahead: Math.round(
            (new Date(y, mo - 1, d).getTime() - startOfToday().getTime()) / 86_400_000
          ),
          source,
        });
        void successHaptic();
        await onCreated({
          match,
          sportName: sport?.display_name ?? sport?.name ?? '',
          dateKey,
          startTime,
          timezone: gameTimezone,
        });
      })
      .catch(() => {
        void warningHaptic();
        Alert.alert(t('common.error'), t('quickGame.error.createFailed'));
      })
      .finally(() => setSubmitting(false));
  }, [
    playerId,
    sportId,
    sport,
    submitting,
    dateKey,
    startTime,
    endTime,
    timezone,
    selectedFacility,
    format,
    playerExpectation,
    effectiveDuration,
    conversationId,
    networkId,
    networkSportId,
    createQuickMatch,
    source,
    onCreated,
    t,
  ]);

  return {
    sportId,
    canPickSport,
    userSports,
    chooseSport: setChosenSportId,
    dayOptions,
    dateKey,
    dateValue,
    selectDay,
    showDatePicker,
    toggleDatePicker: () => setShowDatePicker(v => !v),
    changeDate,
    hourOptions,
    startTime,
    timeValue,
    selectHour,
    showTimePicker,
    toggleTimePicker: () => setShowTimePicker(v => !v),
    changeTime,
    effectiveDuration,
    setDuration,
    facilityOptions,
    selectedFacility,
    setSelectedFacility,
    format,
    setFormat,
    summary,
    submit,
    submitting,
    canSubmit: !!sportId && !!playerId,
  };
}

export type QuickGameForm = ReturnType<typeof useQuickGameForm>;
