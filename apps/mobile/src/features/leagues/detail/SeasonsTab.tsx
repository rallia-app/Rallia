/**
 * Seasons pane: the league's seasons, the open season's roster, and the
 * enrolment, payment and lifecycle controls that go with them.
 */

import React from 'react';
import { Alert, Linking, View, TouchableOpacity } from 'react-native';
import { Ionicons } from '@expo/vector-icons';
import { Button, Text } from '@rallia/shared-components';
import { useEventEarnings } from '@rallia/shared-hooks';
import { getHumanName, lightHaptic } from '@rallia/shared-utils';
import type {
  PlayerRatingReputation,
  PlayerSearchResult,
  Season,
  SeasonMemberWithProfile,
} from '@rallia/shared-services';

import ParticipantRow from '../../../components/ParticipantRow';
import type { TranslationKey } from '../../../hooks';
import { SEASON_STATUS_KEY, Section, memberToPlayer, type ScreenColors } from './components';
import { styles } from './detailStyles';

/** Badge lookups keyed by player id, as returned by usePlayersRatingReputation. */
type MemberBadges = Record<string, PlayerRatingReputation> | undefined;

interface SeasonsTabProps {
  colors: ScreenColors;
  t: (key: TranslationKey, options?: Record<string, string | number>) => string;
  locale: string;
  userId: string | undefined;
  isOrganizer: boolean;
  seasons: Season[];
  openSeason: Season | undefined;
  openSeasonId: string | undefined;
  seasonRoster: SeasonMemberWithProfile[];
  memberBadges: MemberBadges;
  formatDate: (iso: string) => string;
  formatPrice: (
    cents: number,
    currency: string,
    opts: { locale: string; trimZeroCents?: boolean }
  ) => string;
  canParticipateInSeason: boolean;
  isEnrolledInSeason: boolean;
  isPaidSeason: boolean;
  isRemovedFromSeason: boolean;
  /** In a free season by being in the league, before any answer. */
  isFreeSeasonMember: boolean;
  /** What joining the open season costs, after credit. */
  seasonPriceLabel: string | null;
  /** The viewer's receipts by season id. */
  mySeasonReceipts: Record<string, string> | undefined;
  handleOpenCreateSeason: () => void;
  handleCloseSeasonPress: (seasonId: string, version: number, name: string) => void;
  handleCancelSeason: (season: Season) => void;
  handlePlayerPress: (player: PlayerSearchResult) => void;
  handleRemoveSeasonMember: (member: SeasonMemberWithProfile) => void;
  handlePaidEnroll: () => void;
  handleWithdrawSeason: () => void;
  enrollSeasonMut: () => void;
  openSeasonMut: (args: { seasonId: string; versionWas: number }) => void;
  isOpeningSeason: boolean;
  isClosingSeason: boolean;
  isCancellingSeason: boolean;
  isEnrollingSeason: boolean;
  isWithdrawingSeason: boolean;
  isPayingSeason: boolean;
  isConfirmingSeasonPayment: boolean;
  isRefundingSeason: boolean;
}

/** What one paid season collected, open or closed. The owner's view only: the
 *  server refuses a co-organizer, and then nothing shows. */
const SeasonEarningsButton: React.FC<
  Pick<SeasonsTabProps, 'colors' | 't' | 'locale' | 'formatPrice'> & {
    seasonId: string;
    isOpen: boolean;
  }
> = ({ seasonId, isOpen, colors, t, locale, formatPrice }) => {
  const { data: e } = useEventEarnings({ seasonId });
  if (!e) return null;
  const isEmpty = e.paidCount === 0 && e.pendingCount === 0 && e.refundedCents === 0;
  if (isEmpty && !isOpen) return null;
  const money = (cents: number) => formatPrice(cents, e.currency ?? 'CAD', { locale });
  const show = () => {
    const lines = isEmpty
      ? [t('leagueDetail.earnings.none')]
      : [
          t('leagueDetail.earnings.paidLine', {
            count: String(e.paidCount),
            amount: money(e.entryCents),
          }),
          t('leagueDetail.earnings.feesLine', { amount: money(e.serviceFeeCents + e.feeTaxCents) }),
          e.refundedCents > 0
            ? t('leagueDetail.earnings.refundedLine', { amount: money(e.refundedCents) })
            : null,
          e.pendingCount > 0
            ? t('leagueDetail.earnings.pendingLine', { count: String(e.pendingCount) })
            : null,
          e.disputeLostCents > 0
            ? t('leagueDetail.earnings.disputeLostLine', { amount: money(e.disputeLostCents) })
            : null,
          t('leagueDetail.earnings.netLine', { amount: money(e.netToOrganizerCents) }),
          e.heldCents > 0
            ? t('leagueDetail.earnings.heldLine', { amount: money(e.heldCents) })
            : null,
          e.releasedCount > 0
            ? t('leagueDetail.earnings.releasedLine', { count: String(e.releasedCount) })
            : null,
        ].filter(Boolean);
    Alert.alert(t('leagueDetail.earnings.title'), lines.join('\n'), [
      { text: t('leagueDetail.earnings.close') },
    ]);
  };
  return (
    <TouchableOpacity
      onPress={show}
      testID="cta-season-earnings"
      style={[styles.seasonCtaButton, { borderColor: colors.primary }]}
    >
      <Text size="sm" weight="semibold" color={colors.primary}>
        {`${t('leagueDetail.earnings.row')} · ${money(e.netToOrganizerCents)}`}
      </Text>
    </TouchableOpacity>
  );
};

export const SeasonsTab: React.FC<SeasonsTabProps> = ({
  colors,
  t,
  locale,
  userId,
  isOrganizer,
  seasons,
  openSeason,
  openSeasonId,
  seasonRoster,
  memberBadges,
  formatDate,
  formatPrice,
  canParticipateInSeason,
  isEnrolledInSeason,
  isPaidSeason,
  isRemovedFromSeason,
  isFreeSeasonMember,
  seasonPriceLabel,
  mySeasonReceipts,
  handleOpenCreateSeason,
  handleCloseSeasonPress,
  handleCancelSeason,
  handlePlayerPress,
  handleRemoveSeasonMember,
  handlePaidEnroll,
  handleWithdrawSeason,
  enrollSeasonMut,
  openSeasonMut,
  isOpeningSeason,
  isClosingSeason,
  isCancellingSeason,
  isEnrollingSeason,
  isWithdrawingSeason,
  isPayingSeason,
  isConfirmingSeasonPayment,
  isRefundingSeason,
}) => (
  <View style={styles.tabContent}>
    <Section title={t('leagueDetail.sections.seasons')} colors={colors}>
      {seasons.length === 0 ? (
        <View style={styles.participantEmpty}>
          <Text size="sm" color={colors.textMuted}>
            {t('leagueDetail.noSeasons')}
          </Text>
        </View>
      ) : (
        seasons.map(s => {
          const statusBg =
            s.status === 'open'
              ? colors.statusPositiveBg
              : s.status === 'draft'
                ? colors.statusNeutralBg
                : colors.statusMutedBg;
          const statusFg =
            s.status === 'open'
              ? colors.statusPositiveText
              : s.status === 'draft'
                ? colors.statusNeutralText
                : colors.statusMutedText;
          return (
            <View key={s.id} style={[styles.seasonCard, { borderBottomColor: colors.border }]}>
              <View style={styles.seasonCardHeader}>
                <View style={styles.seasonCardInfo}>
                  <Text size="base" weight="semibold" color={colors.text} numberOfLines={1}>
                    {s.name}
                  </Text>
                  <Text size="xs" color={colors.textMuted}>
                    {formatDate(s.start_date)} – {formatDate(s.end_date)}
                  </Text>
                  {(s.entry_fee_cents ?? 0) > 0 && (
                    // The price was invisible outside the enroll CTA (open
                    // seasons only) — a draft's fee showed nowhere, so an
                    // organizer opened a paid season blind to its price.
                    <Text size="xs" weight="semibold" color={colors.text}>
                      {t('leagueDetail.seasonEntryFee').replace(
                        '{amount}',
                        formatPrice(s.entry_fee_cents ?? 0, s.currency ?? 'CAD', { locale })
                      )}
                    </Text>
                  )}
                </View>
                <View style={[styles.seasonStatusPill, { backgroundColor: statusBg }]}>
                  <Text size="xs" weight="semibold" color={statusFg}>
                    {t(SEASON_STATUS_KEY[s.status] as TranslationKey)}
                  </Text>
                </View>
              </View>
              {isOrganizer && s.status === 'draft' && (
                <TouchableOpacity
                  onPress={() => {
                    lightHaptic();
                    openSeasonMut({ seasonId: s.id, versionWas: s.version });
                  }}
                  disabled={isOpeningSeason}
                  testID="cta-open-season"
                  style={[styles.seasonCtaButton, { borderColor: colors.primary }]}
                >
                  <Text size="sm" weight="semibold" color={colors.primary}>
                    {t('leagueDetail.actions.openSeason')}
                  </Text>
                </TouchableOpacity>
              )}
              {isOrganizer &&
                (s.status === 'open' || s.status === 'closed') &&
                (s.entry_fee_cents ?? 0) > 0 && (
                  <SeasonEarningsButton
                    seasonId={s.id}
                    isOpen={s.status === 'open'}
                    colors={colors}
                    t={t}
                    locale={locale}
                    formatPrice={formatPrice}
                  />
                )}
              {mySeasonReceipts?.[s.id] && (
                <Button
                  variant="outline"
                  size="sm"
                  onPress={() => void Linking.openURL(mySeasonReceipts[s.id])}
                  testID="cta-season-receipt"
                >
                  {t('eventPayments.receipt')}
                </Button>
              )}
              {isOrganizer && s.status === 'open' && (
                <TouchableOpacity
                  onPress={() => handleCloseSeasonPress(s.id, s.version, s.name)}
                  disabled={isClosingSeason}
                  testID="cta-close-season"
                  style={[styles.seasonCtaButton, { borderColor: colors.danger }]}
                >
                  <Text size="sm" weight="semibold" color={colors.danger}>
                    {isClosingSeason
                      ? t('leagueDetail.actions.closingSeason')
                      : t('leagueDetail.actions.closeSeason')}
                  </Text>
                </TouchableOpacity>
              )}
              {/* Cancel (abort + refund) is offered on draft and open
                      seasons, quieter than close since close is the normal
                      end and cancel triggers refunds. */}
              {isOrganizer && (s.status === 'draft' || s.status === 'open') && (
                <TouchableOpacity
                  onPress={() => handleCancelSeason(s)}
                  disabled={isCancellingSeason}
                  testID="cta-cancel-season"
                  style={styles.seasonCancelAction}
                >
                  <Text size="sm" weight="semibold" color={colors.danger}>
                    {isCancellingSeason
                      ? t('leagueDetail.seasonLifecycle.cancelling')
                      : t('leagueDetail.seasonLifecycle.cancel')}
                  </Text>
                </TouchableOpacity>
              )}
            </View>
          );
        })
      )}
    </Section>

    {openSeason && (
      <Section title={t('leagueDetail.roster.title')} colors={colors}>
        {seasonRoster.length === 0 ? (
          // Only a paid season has a first joiner; on a free one every active
          // member already plays, so this would contradict the note below.
          isPaidSeason ? (
            <View style={styles.participantEmpty}>
              <Text size="sm" color={colors.textMuted}>
                {t('leagueDetail.roster.empty')}
              </Text>
            </View>
          ) : null
        ) : (
          <>
            <Text
              size="xs"
              weight="semibold"
              color={colors.textMuted}
              style={styles.rosterCountLabel}
            >
              {t('leagueDetail.roster.count', { count: String(seasonRoster.length) })}
            </Text>
            {seasonRoster.map(m => (
              <ParticipantRow
                key={m.id}
                player={memberToPlayer(m, memberBadges?.[m.user_id])}
                onPress={handlePlayerPress}
                colors={colors}
                showDivider
                trailingActions={
                  isOrganizer && m.user_id !== userId && m.status === 'enrolled'
                    ? [
                        {
                          icon: 'person-remove-outline',
                          color: colors.danger,
                          accessibilityLabel: t('leagueDetail.roster.removeAccessibility', {
                            name: getHumanName(m.profile, t('leagueDetail.unknownMember')),
                          }),
                          onPress: () => handleRemoveSeasonMember(m),
                        },
                      ]
                    : undefined
                }
              />
            ))}
          </>
        )}
        {isRemovedFromSeason ? (
          <Text size="xs" color={colors.textMuted} testID="season-removed-note">
            {t('leagueDetail.roster.removedByOrganizer')}
          </Text>
        ) : isEnrolledInSeason || isFreeSeasonMember ? (
          // Also for someone who left the league first: their place and refund
          // are still here.
          <>
            {isFreeSeasonMember && (
              <Text size="xs" color={colors.textMuted} testID="season-auto-enrolled-note">
                {t('leagueDetail.roster.autoEnrolled')}
              </Text>
            )}
            <TouchableOpacity
              onPress={handleWithdrawSeason}
              disabled={isWithdrawingSeason || isRefundingSeason}
              testID="cta-leave-season"
              style={[styles.seasonCtaButton, { borderColor: colors.danger }]}
            >
              <Text size="sm" weight="semibold" color={colors.danger}>
                {isWithdrawingSeason || isRefundingSeason
                  ? t('leagueDetail.roster.leaving')
                  : t('leagueDetail.roster.leave')}
              </Text>
            </TouchableOpacity>
          </>
        ) : canParticipateInSeason ? (
          <TouchableOpacity
            onPress={() => {
              lightHaptic();
              // Paid seasons must go through Stripe: season_enroll is
              // blocked by the payment-required trigger.
              if (isPaidSeason) void handlePaidEnroll();
              else enrollSeasonMut();
            }}
            disabled={isEnrollingSeason || isPayingSeason}
            testID="cta-enroll-season"
            style={[styles.seasonCtaButton, { borderColor: colors.primary }]}
          >
            <Text size="sm" weight="semibold" color={colors.primary}>
              {isConfirmingSeasonPayment
                ? t('eventPayments.confirming')
                : isEnrollingSeason || isPayingSeason
                  ? t('leagueDetail.roster.enrolling')
                  : isPaidSeason && seasonPriceLabel
                    ? t('leagueDetail.paid.enrollFor', { amount: seasonPriceLabel })
                    : t('leagueDetail.roster.enroll')}
            </Text>
          </TouchableOpacity>
        ) : null}
      </Section>
    )}

    {isOrganizer && (
      <TouchableOpacity
        onPress={handleOpenCreateSeason}
        style={[styles.primaryButton, { backgroundColor: colors.primary }]}
        testID="cta-create-season"
      >
        <Ionicons name="add-outline" size={20} color="#ffffff" />
        <Text size="base" weight="semibold" color="#ffffff">
          {t('leagueDetail.createSeason.submit')}
        </Text>
      </TouchableOpacity>
    )}
  </View>
);

export default SeasonsTab;
