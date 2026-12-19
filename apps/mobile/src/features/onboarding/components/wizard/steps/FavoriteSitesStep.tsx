/**
 * FavoriteSitesStep Component
 *
 * Onboarding step to select favorite facilities/sites.
 * Single sport: at least 2 facilities.
 * Both sports: at least 2 tennis facilities AND 2 pickleball facilities.
 * Dual-sport facilities count toward both counters.
 * Uses useFacilitySearch hook for searching facilities by name and location.
 */

import React, { useState, useCallback, useMemo, useEffect, useRef } from 'react';
import {
  View,
  StyleSheet,
  TouchableOpacity,
  ActivityIndicator,
  TextInput,
  Platform,
  type ScrollView,
} from 'react-native';
import { ScrollView as SheetScrollView } from 'react-native-actions-sheet';
import AsyncStorage from '@react-native-async-storage/async-storage';
import { Ionicons } from '@expo/vector-icons';
import { Text, EmptyState } from '@rallia/shared-components';
import { spacingPixels, radiusPixels } from '@rallia/design-system';
import {
  formatDistance,
  lightHaptic,
  selectionHaptic,
  successHaptic,
  MIN_FAVORITE_FACILITIES,
} from '@rallia/shared-utils';
import { isRealSportId, fallbackSportSlug } from '@rallia/shared-services';
import { useFacilitySearch, useSports } from '@rallia/shared-hooks';
import type { FacilitySearchResult } from '@rallia/shared-types';
import type { TranslationKey } from '@rallia/shared-translations';

import { computeFavoriteSportCounts } from '#/features/onboarding/hooks/useOnboardingWizard';
import {
  GUEST_SPORTS_STORAGE_KEY,
  type OnboardingFormData,
} from '#/features/onboarding/hooks/useOnboardingWizard';
import { useEffectiveLocation } from '#/hooks/useEffectiveLocation';
import { SearchBar } from '#/components/SearchBar';

import TennisCourtIcon from '../../../../../../assets/icons/tennis-court.svg';
import { useDistanceUnit } from '#/hooks';

// =============================================================================
// TYPES
// =============================================================================

interface ThemeColors {
  background: string;
  cardBackground: string;
  text: string;
  textSecondary: string;
  textMuted: string;
  border: string;
  buttonActive: string;
  buttonInactive: string;
  buttonTextActive: string;
  success?: string;
}

interface FavoriteSitesStepProps {
  formData: OnboardingFormData;
  onUpdateFormData: (updates: Partial<OnboardingFormData>) => void;
  colors: ThemeColors;
  t: (key: TranslationKey) => string;
  isDark: boolean;
  /** Sport IDs for filtering facilities */
  sportIds: string[] | undefined;
  /** Sport names matching sportIds order */
  sportNames: string[];
  /** Whether the user selected tennis */
  hasTennis: boolean;
  /** Whether the user selected pickleball */
  hasPickleball: boolean;
  /** User's latitude for distance calculation */
  latitude: number | null;
  /** User's longitude for distance calculation */
  longitude: number | null;
}

// =============================================================================
// CONSTANTS
// =============================================================================

// Per-sport minimum, shared with the wizard gate and the SQL invariant.
const MIN_SINGLE_SPORT = MIN_FAVORITE_FACILITIES;
const MIN_BOTH_SPORTS = MIN_FAVORITE_FACILITIES;

// Fallback location (Parc Jeanne-Mance, Montréal) used when the user has no
// saved coordinates and device location is unavailable, so the facility list
// still resolves instead of stranding on the "no location" empty state.
const JEANNE_MANCE_PARK_FALLBACK = { latitude: 45.5145, longitude: -73.5836 } as const;

// Fallback sports (by slug) searched when no sport reached the step, resolved
// to real sport UUIDs via useSports() so facilities still display.
const FALLBACK_SPORT_SLUGS = ['tennis', 'pickleball'];

// =============================================================================
// HELPER FUNCTIONS
// =============================================================================

/**
 * Get the display labels for sports a facility supports.
 */
function getSportLabels(
  facility: FacilitySearchResult,
  sportIds: string[],
  sportNames: string[]
): string[] {
  const facilitySpIds = facility.sport_ids ?? [];
  const labels: string[] = [];
  for (let i = 0; i < sportIds.length; i++) {
    if (facilitySpIds.includes(sportIds[i])) {
      const name = sportNames[i];
      labels.push(name.charAt(0).toUpperCase() + name.slice(1));
    }
  }
  return labels;
}

// =============================================================================
// SUB-COMPONENTS
// =============================================================================

interface FacilityCardProps {
  facility: FacilitySearchResult;
  isSelected: boolean;
  onPress: () => void;
  colors: ThemeColors;
  showSportTags: boolean;
  sportLabels: string[];
}

const FacilityCard: React.FC<FacilityCardProps> = ({
  facility,
  isSelected,
  onPress,
  colors,
  showSportTags,
  sportLabels,
}) => {
  const distanceUnit = useDistanceUnit();
  return (
    <TouchableOpacity
      style={[
        styles.facilityCard,
        {
          backgroundColor: isSelected ? `${colors.buttonActive}15` : colors.buttonInactive,
          borderColor: isSelected ? colors.buttonActive : colors.border,
        },
      ]}
      onPress={onPress}
      activeOpacity={0.7}
    >
      <View style={styles.facilityCardContent}>
        {/* Facility icon */}
        <View
          style={[
            styles.facilityIconContainer,
            { backgroundColor: isSelected ? colors.buttonActive : colors.border },
          ]}
        >
          <View style={{ transform: [{ rotate: '90deg' }] }}>
            <TennisCourtIcon
              width={20}
              height={20}
              stroke={isSelected ? colors.buttonTextActive : colors.textMuted}
            />
          </View>
        </View>

        {/* Facility info */}
        <View style={styles.facilityInfo}>
          <Text
            size="base"
            weight={isSelected ? 'semibold' : 'medium'}
            color={isSelected ? colors.buttonActive : colors.text}
            numberOfLines={1}
          >
            {facility.name}
          </Text>
          <Text size="sm" color={colors.textMuted} numberOfLines={1}>
            {[facility.address, facility.city].filter(Boolean).join(', ')}
          </Text>
          {/* Sport tags */}
          {showSportTags && sportLabels.length > 0 && (
            <View style={styles.sportTagsRow}>
              {sportLabels.map(label => (
                <View
                  key={label}
                  style={[styles.sportTag, { backgroundColor: `${colors.buttonActive}20` }]}
                >
                  <Text size="xs" weight="medium" color={colors.buttonActive}>
                    {label}
                  </Text>
                </View>
              ))}
            </View>
          )}
        </View>

        {/* Distance and selection indicator */}
        <View style={styles.facilityCardRight}>
          {facility.distance_meters !== null && (
            <Text size="xs" color={colors.textSecondary} style={styles.distanceText}>
              {formatDistance(facility.distance_meters, distanceUnit)}
            </Text>
          )}
          {isSelected && <Ionicons name="checkmark-circle" size={22} color={colors.buttonActive} />}
        </View>
      </View>
    </TouchableOpacity>
  );
};

interface SelectedFacilityBadgeProps {
  facility: FacilitySearchResult;
  onRemove: () => void;
  colors: ThemeColors;
  order: number;
}

const SelectedFacilityBadge: React.FC<SelectedFacilityBadgeProps> = ({
  facility,
  onRemove,
  colors,
  order,
}) => (
  <View
    style={[
      styles.selectedBadge,
      { backgroundColor: `${colors.buttonActive}15`, borderColor: colors.buttonActive },
    ]}
  >
    <View style={[styles.orderBadge, { backgroundColor: colors.buttonActive }]}>
      <Text size="xs" weight="bold" color={colors.buttonTextActive}>
        {order}
      </Text>
    </View>
    <Text
      size="sm"
      weight="medium"
      color={colors.text}
      numberOfLines={1}
      style={styles.selectedBadgeName}
    >
      {facility.name}
    </Text>
    <TouchableOpacity
      onPress={onRemove}
      hitSlop={{ top: 10, bottom: 10, left: 10, right: 10 }}
      style={styles.removeBadgeButton}
    >
      <Ionicons name="close-circle" size={20} color={colors.buttonActive} />
    </TouchableOpacity>
  </View>
);

// =============================================================================
// SPORT COUNTER ROW
// =============================================================================

interface SportCounterRowProps {
  label: string;
  count: number;
  target: number;
  colors: ThemeColors;
}

const SportCounterBadge: React.FC<SportCounterRowProps> = ({ label, count, target, colors }) => {
  const met = count >= target;
  const accentColor = met ? (colors.success ?? colors.buttonActive) : colors.textMuted;
  return (
    <View
      style={[
        styles.sportCounterBadge,
        {
          backgroundColor: met ? `${accentColor}15` : 'transparent',
          borderColor: accentColor,
        },
      ]}
    >
      {met && <Ionicons name="checkmark-circle" size={16} color={accentColor} />}
      <Text size="sm" weight="bold" color={accentColor}>
        {label}
      </Text>
      <Text size="sm" weight="semibold" color={accentColor}>
        {count}/{target}
      </Text>
    </View>
  );
};

// =============================================================================
// MAIN COMPONENT
// =============================================================================

export const FavoriteSitesStep: React.FC<FavoriteSitesStepProps> = ({
  formData,
  onUpdateFormData,
  colors,
  t,
  isDark: _isDark,
  sportIds,
  sportNames,
  hasTennis,
  hasPickleball,
  latitude: propLatitude,
  longitude: propLongitude,
}) => {
  const [searchQuery, setSearchQuery] = useState('');

  const bothSports = hasTennis && hasPickleball;

  const { location: effectiveLocation, isLoading: locationLoading } = useEffectiveLocation();
  const { sports: allSports, loading: sportsLoading } = useSports();

  // Coordinate fallback: saved location → device location → Parc Jeanne-Mance.
  // Defer the park fallback until device location finishes loading so we don't
  // flash park results and then re-search when the real location resolves.
  const latitude =
    propLatitude ??
    effectiveLocation?.latitude ??
    (locationLoading ? null : JEANNE_MANCE_PARK_FALLBACK.latitude);
  const longitude =
    propLongitude ??
    effectiveLocation?.longitude ??
    (locationLoading ? null : JEANNE_MANCE_PARK_FALLBACK.longitude);

  // Sport fallback. Two broken shapes can reach this step via formData: no
  // sport ids at all, or placeholder `*-fallback` ids persisted when the
  // pre-onboarding catalog fetch failed. The placeholders are not uuids — the
  // facility search RPC rejects them wholesale (22P02) and the step strands on
  // "no facilities nearby". Recover the real selection from the placeholder
  // slugs themselves, else from AsyncStorage (the same key the wizard seeds
  // from), resolved to live catalog UUIDs. Only when nothing can be recovered
  // do we default to tennis + pickleball so facilities still display.
  const realSportIds = useMemo(() => (sportIds ?? []).filter(isRealSportId), [sportIds]);
  const needsSportFallback = realSportIds.length === 0;

  const [guestSports, setGuestSports] = useState<{ loaded: boolean; names: string[] }>({
    loaded: false,
    names: [],
  });
  useEffect(() => {
    if (!needsSportFallback) return;
    let cancelled = false;
    AsyncStorage.getItem(GUEST_SPORTS_STORAGE_KEY)
      .then(raw => {
        if (cancelled) return;
        let names: string[] = [];
        if (raw) {
          try {
            const parsed: unknown = JSON.parse(raw);
            if (Array.isArray(parsed)) {
              names = (parsed as Array<{ name?: string }>)
                .map(s => s?.name)
                .filter((n): n is string => !!n);
            }
          } catch {
            // ignore malformed payload — fall through to the default fallback
          }
        }
        setGuestSports({ loaded: true, names });
      })
      .catch(() => {
        if (!cancelled) setGuestSports({ loaded: true, names: [] });
      });
    return () => {
      cancelled = true;
    };
  }, [needsSportFallback]);

  const sportIdBySlug = useMemo(
    () => new Map(allSports.map(s => [s.name, s.id] as const)),
    [allSports]
  );

  // The user's real selection, mapped to live UUIDs. Placeholder ids carry
  // their sport slug, so they are the most direct record of what the user
  // picked; storage names are the fallback for the ids-missing case.
  const recoveredSportIds = useMemo(() => {
    if (!needsSportFallback || sportIdBySlug.size === 0) return [];
    const slugsFromPlaceholders = (sportIds ?? [])
      .map(fallbackSportSlug)
      .filter((slug): slug is string => !!slug);
    const names = slugsFromPlaceholders.length ? slugsFromPlaceholders : guestSports.names;
    return names.map(name => sportIdBySlug.get(name)).filter((id): id is string => !!id);
  }, [needsSportFallback, sportIdBySlug, sportIds, guestSports.names]);

  // Effective IDs driving the search: real selection → recovered selection →
  // tennis + pickleball safety net. `undefined` while sources are still loading.
  const effectiveSportIds = useMemo(() => {
    if (realSportIds.length) return realSportIds;
    if (recoveredSportIds.length) return recoveredSportIds;
    if (!guestSports.loaded || sportIdBySlug.size === 0) return undefined;
    const fallbackIds = FALLBACK_SPORT_SLUGS.map(slug => sportIdBySlug.get(slug)).filter(
      (id): id is string => !!id
    );
    return fallbackIds.length ? fallbackIds : undefined;
  }, [realSportIds, recoveredSportIds, guestSports.loaded, sportIdBySlug]);

  // Repair formData with the recovered *real* selection so the favorites save
  // (which keys off selectedSportIds) persists rows. IDs only — selectedSportNames
  // is left untouched so the wizard's computed step list can't shift mid-flow.
  // The hardcoded tennis + pickleball default is never written back.
  useEffect(() => {
    if (realSportIds.length || recoveredSportIds.length === 0) return;
    onUpdateFormData({ selectedSportIds: recoveredSportIds });
  }, [realSportIds, recoveredSportIds, onUpdateFormData]);

  // Use facility search hook
  const {
    facilities: searchResults,
    isLoading: facilitiesLoading,
    hasNextPage,
    fetchNextPage,
    isFetchingNextPage,
  } = useFacilitySearch({
    sportIds: effectiveSportIds,
    latitude: latitude ?? undefined,
    longitude: longitude ?? undefined,
    searchQuery,
    enabled: !!effectiveSportIds?.length && latitude !== null && longitude !== null,
  });

  // Combined loading state. Wait on the sport catalog + storage recovery only
  // when we actually need the fallback, so the normal (sport-selected) path is
  // unaffected.
  const isLoading =
    facilitiesLoading ||
    (locationLoading && latitude === null) ||
    (needsSportFallback && (sportsLoading || !guestSports.loaded));

  // Get selected facilities from form data (array of FacilitySearchResult)
  // Memoize to prevent dependency changes on every render
  const selectedFacilities = useMemo(
    () => formData.favoriteFacilities || [],
    [formData.favoriteFacilities]
  );
  const selectedFacilityIds = useMemo(
    () => selectedFacilities.map(f => f.id),
    [selectedFacilities]
  );

  // Compute per-sport counts
  const sportCounts = useMemo(() => computeFavoriteSportCounts(formData), [formData]);

  // Check if a facility is selected
  const isFacilitySelected = useCallback(
    (facilityId: string) => selectedFacilityIds.includes(facilityId),
    [selectedFacilityIds]
  );

  // Handle facility selection toggle
  const handleFacilityPress = useCallback(
    (facility: FacilitySearchResult) => {
      const isCurrentlySelected = isFacilitySelected(facility.id);

      if (isCurrentlySelected) {
        // Remove from selection
        lightHaptic();
        const newFacilities = selectedFacilities.filter(f => f.id !== facility.id);
        onUpdateFormData({ favoriteFacilities: newFacilities });
      } else {
        successHaptic();
        const newFacilities = [...selectedFacilities, facility];
        onUpdateFormData({ favoriteFacilities: newFacilities });
        // Clear search input after selecting a facility
        setSearchQuery('');
      }
    },
    [isFacilitySelected, selectedFacilities, onUpdateFormData, setSearchQuery]
  );

  // Handle removing a selected facility
  const handleRemoveFacility = useCallback(
    (facilityId: string) => {
      selectionHaptic();
      const newFacilities = selectedFacilities.filter(f => f.id !== facilityId);
      onUpdateFormData({ favoriteFacilities: newFacilities });
    },
    [selectedFacilities, onUpdateFormData]
  );

  // Filter out already selected facilities from search results
  const filteredSearchResults = useMemo(() => {
    return searchResults.filter(f => !selectedFacilityIds.includes(f.id));
  }, [searchResults, selectedFacilityIds]);

  // Lift the search field to the top on focus so results stay visible above the keyboard.
  const scrollViewRef = useRef<ScrollView>(null);
  const searchSectionY = useRef(0);
  const handleSearchFocus = useCallback(() => {
    setTimeout(
      () => {
        scrollViewRef.current?.scrollTo({
          y: Math.max(0, searchSectionY.current - spacingPixels[2]),
          animated: true,
        });
      },
      Platform.OS === 'ios' ? 300 : 100
    );
  }, []);

  // Handle scroll to load more
  const handleScroll = useCallback(
    (event: {
      nativeEvent: {
        layoutMeasurement: { height: number };
        contentOffset: { y: number };
        contentSize: { height: number };
      };
    }) => {
      const { layoutMeasurement, contentOffset, contentSize } = event.nativeEvent;
      const paddingToBottom = 100;
      const isCloseToBottom =
        layoutMeasurement.height + contentOffset.y >= contentSize.height - paddingToBottom;

      if (isCloseToBottom && hasNextPage && !isFetchingNextPage) {
        fetchNextPage();
      }
    },
    [hasNextPage, isFetchingNextPage, fetchNextPage]
  );

  // Render empty state when no facilities found
  const renderEmptyState = () => {
    if (isLoading) {
      return (
        <View style={styles.emptyState}>
          <ActivityIndicator size="large" color={colors.buttonActive} />
          <Text size="sm" color={colors.textMuted} style={styles.emptyStateText}>
            {t('onboarding.favoriteSitesStep.loading')}
          </Text>
        </View>
      );
    }

    if (!effectiveSportIds?.length) {
      return (
        <EmptyState
          variant="sheet"
          icon={<Ionicons name="alert-circle-outline" size={36} color={colors.buttonActive} />}
          title={t('onboarding.favoriteSitesStep.noSportSelected')}
        />
      );
    }

    if (latitude === null || longitude === null) {
      return (
        <EmptyState
          variant="sheet"
          icon={<Ionicons name="location-outline" size={36} color={colors.buttonActive} />}
          title={t('onboarding.favoriteSitesStep.noLocation')}
        />
      );
    }

    if (searchQuery && filteredSearchResults.length === 0) {
      return (
        <EmptyState
          variant="sheet"
          icon={<Ionicons name="search-outline" size={36} color={colors.buttonActive} />}
          title={t('onboarding.favoriteSitesStep.noResults')}
        />
      );
    }

    if (filteredSearchResults.length === 0) {
      return (
        <EmptyState
          variant="sheet"
          icon={
            <View style={{ transform: [{ rotate: '90deg' }] }}>
              <TennisCourtIcon width={40} height={40} stroke={colors.buttonActive} />
            </View>
          }
          title={t('onboarding.favoriteSitesStep.noFacilitiesNearby')}
        />
      );
    }

    return null;
  };

  return (
    <SheetScrollView
      ref={scrollViewRef}
      style={styles.container}
      contentContainerStyle={styles.contentContainer}
      showsVerticalScrollIndicator={false}
      keyboardShouldPersistTaps="handled"
      keyboardDismissMode="on-drag"
      onScroll={handleScroll}
      scrollEventThrottle={400}
    >
      {/* Title */}
      <Text size="xl" weight="bold" color={colors.text} style={styles.title}>
        {t('onboarding.favoriteSitesStep.title')}
      </Text>
      <Text size="base" color={colors.textSecondary} style={styles.subtitle}>
        {bothSports
          ? t('onboarding.favoriteSitesStep.subtitleBothSports')
          : t('onboarding.favoriteSitesStep.subtitle')}
      </Text>

      {/* Optional hint - at top so users see it before scrolling */}
      <View style={styles.hintContainer}>
        <Ionicons name="information-circle-outline" size={16} color={colors.textMuted} />
        <Text size="xs" color={colors.textMuted} style={styles.hintText}>
          {t('onboarding.favoriteSitesStep.hint')}
        </Text>
      </View>

      {/* Selection counters */}
      <View style={styles.counterContainer}>
        {bothSports ? (
          <View style={styles.counterRow}>
            <SportCounterBadge
              label={t('onboarding.favoriteSitesStep.tennisCount')}
              count={sportCounts.tennisCount}
              target={MIN_BOTH_SPORTS}
              colors={colors}
            />
            <SportCounterBadge
              label={t('onboarding.favoriteSitesStep.pickleballCount')}
              count={sportCounts.pickleballCount}
              target={MIN_BOTH_SPORTS}
              colors={colors}
            />
          </View>
        ) : (
          <Text
            size="sm"
            weight="semibold"
            color={
              selectedFacilities.length >= MIN_SINGLE_SPORT ? colors.buttonActive : colors.textMuted
            }
          >
            {selectedFacilities.length} / {MIN_SINGLE_SPORT}{' '}
            {t('onboarding.favoriteSitesStep.selected')}
          </Text>
        )}
      </View>

      {/* Selected facilities badges */}
      {selectedFacilities.length > 0 && (
        <View style={styles.selectedContainer}>
          {selectedFacilities.map((facility, index) => (
            <SelectedFacilityBadge
              key={facility.id}
              facility={facility}
              onRemove={() => handleRemoveFacility(facility.id)}
              colors={colors}
              order={index + 1}
            />
          ))}
        </View>
      )}

      {/* Search input */}
      <View
        style={styles.searchSection}
        onLayout={e => {
          searchSectionY.current = e.nativeEvent.layout.y;
        }}
      >
        <Text size="sm" weight="semibold" color={colors.textSecondary} style={styles.label}>
          {t('onboarding.favoriteSitesStep.searchLabel')}
        </Text>
        <SearchBar
          value={searchQuery}
          onChangeText={setSearchQuery}
          placeholder={t('onboarding.favoriteSitesStep.searchPlaceholder')}
          colors={colors}
          InputComponent={TextInput}
          onFocus={handleSearchFocus}
        />
      </View>

      {/* Facility list */}
      <View style={styles.facilityListSection}>
        {filteredSearchResults.length > 0 ? (
          <>
            {filteredSearchResults.map(facility => (
              <FacilityCard
                key={facility.id}
                facility={facility}
                isSelected={isFacilitySelected(facility.id)}
                onPress={() => handleFacilityPress(facility)}
                colors={colors}
                showSportTags={bothSports}
                sportLabels={
                  bothSports && sportIds ? getSportLabels(facility, sportIds, sportNames) : []
                }
              />
            ))}
            {isFetchingNextPage && (
              <View style={styles.footerLoader}>
                <ActivityIndicator size="small" color={colors.buttonActive} />
              </View>
            )}
          </>
        ) : (
          renderEmptyState()
        )}
      </View>
    </SheetScrollView>
  );
};

// =============================================================================
// STYLES
// =============================================================================

const styles = StyleSheet.create({
  container: {
    flex: 1,
  },
  contentContainer: {
    paddingHorizontal: spacingPixels[4],
    paddingBottom: spacingPixels[12],
  },
  title: {
    marginTop: spacingPixels[4],
    marginBottom: spacingPixels[2],
  },
  subtitle: {
    marginBottom: spacingPixels[6],
  },
  counterContainer: {
    alignItems: 'center',
    marginBottom: spacingPixels[4],
  },
  counterRow: {
    flexDirection: 'row',
    justifyContent: 'center',
    gap: spacingPixels[3],
  },
  sportCounterBadge: {
    flexDirection: 'row',
    alignItems: 'center',
    gap: spacingPixels[1],
    paddingVertical: spacingPixels[2],
    paddingHorizontal: spacingPixels[3],
    borderRadius: radiusPixels.md,
    borderWidth: 1,
  },
  selectedContainer: {
    marginBottom: spacingPixels[6],
    gap: spacingPixels[2],
  },
  selectedBadge: {
    flexDirection: 'row',
    alignItems: 'center',
    paddingVertical: spacingPixels[2],
    paddingHorizontal: spacingPixels[3],
    borderRadius: radiusPixels.md,
    borderWidth: 1,
  },
  orderBadge: {
    width: 22,
    height: 22,
    borderRadius: 11,
    alignItems: 'center',
    justifyContent: 'center',
    marginRight: spacingPixels[2],
  },
  selectedBadgeName: {
    flex: 1,
    marginRight: spacingPixels[2],
  },
  removeBadgeButton: {
    padding: spacingPixels[1],
  },
  searchSection: {
    marginBottom: spacingPixels[4],
  },
  label: {
    marginBottom: spacingPixels[2],
  },
  facilityListSection: {
    minHeight: 200,
  },
  facilityCard: {
    borderRadius: radiusPixels.md,
    borderWidth: 1,
    marginBottom: spacingPixels[2],
    overflow: 'hidden',
  },
  facilityCardContent: {
    flexDirection: 'row',
    alignItems: 'center',
    padding: spacingPixels[3],
  },
  facilityIconContainer: {
    width: 40,
    height: 40,
    borderRadius: radiusPixels.md,
    alignItems: 'center',
    justifyContent: 'center',
    marginRight: spacingPixels[3],
  },
  facilityInfo: {
    flex: 1,
    marginRight: spacingPixels[2],
  },
  sportTagsRow: {
    flexDirection: 'row',
    gap: spacingPixels[1],
    marginTop: spacingPixels[1],
  },
  sportTag: {
    paddingHorizontal: spacingPixels[2],
    paddingVertical: 2,
    borderRadius: radiusPixels.md,
  },
  facilityCardRight: {
    alignItems: 'flex-end',
    gap: spacingPixels[1],
  },
  distanceText: {
    marginBottom: spacingPixels[1],
  },
  emptyState: {
    alignItems: 'center',
    justifyContent: 'center',
    paddingVertical: spacingPixels[10],
  },
  emptyStateText: {
    marginTop: spacingPixels[4],
    textAlign: 'center',
  },
  footerLoader: {
    paddingVertical: spacingPixels[4],
    alignItems: 'center',
  },
  hintContainer: {
    flexDirection: 'row',
    alignItems: 'flex-start',
    marginBottom: spacingPixels[4],
    paddingHorizontal: spacingPixels[2],
    gap: spacingPixels[2],
  },
  hintText: {
    flex: 1,
    lineHeight: 18,
  },
});
