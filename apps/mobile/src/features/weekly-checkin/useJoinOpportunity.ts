/**
 * One-click join for the weekly check-in "Games for you" step.
 *
 * Wraps the joinMatch service (which decides joined/requested/waitlisted from
 * join_mode + capacity, enforces the gender gate, and fires the host/participant
 * notifications) and layers on the caller-side concerns the detail sheet
 * normally owns: analytics, query invalidation, haptics, and a toast — minus the
 * MatchDetailSheet round-trip.
 *
 * Tracks a per-match outcome so the card CTA can flip to a disabled
 * "Joined" / "Requested" state, and a single in-flight id so the row that was
 * tapped shows a spinner without locking the whole list.
 */
import { useCallback, useState } from 'react';
import { useQueryClient } from '@tanstack/react-query';
import { joinMatch } from '@rallia/shared-services';
import { matchKeys } from '@rallia/shared-hooks';
import { useToast } from '@rallia/shared-components';
import { errorHaptic, mediumHaptic, successHaptic } from '@rallia/shared-utils';
import type { MatchWithDetails } from '@rallia/shared-types';

import * as Analytics from '#/services/analytics';
import { useTranslation } from '#/hooks';
import { rpcErrorMessage } from '#/utils/rpcErrorMessage';
import { promptNotificationsAfterJoin } from '#/features/notifications/promptNotificationsAfterJoin';

export type JoinOutcome = 'joined' | 'requested' | 'waitlisted';

const DEFAULT_DISCOVERY_SOURCE = 'weekly_checkin';

export interface UseJoinOpportunityOptions {
  /** Analytics `discovery_source` bucket. Defaults to 'weekly_checkin'. */
  source?: string;
  /**
   * How to surface a join failure. Defaults to a toast. The onboarding games
   * step passes an Alert-based reporter because toasts render behind its bottom
   * sheet and would otherwise be invisible.
   */
  notifyError?: (message: string) => void;
}

function spotsLeft(match: MatchWithDetails): number {
  const total = match.format === 'doubles' ? 4 : 2;
  const joined = match.participants?.filter(p => p.status === 'joined').length ?? 0;
  return Math.max(0, total - joined);
}

export function useJoinOpportunity(
  playerId: string | null,
  options: UseJoinOpportunityOptions = {}
) {
  const { source: discoverySource = DEFAULT_DISCOVERY_SOURCE, notifyError } = options;
  const qc = useQueryClient();
  const toast = useToast();
  const { t } = useTranslation();

  const [outcomes, setOutcomes] = useState<Record<string, JoinOutcome>>({});
  const [pendingId, setPendingId] = useState<string | null>(null);

  const join = useCallback(
    async (match: MatchWithDetails) => {
      if (!playerId || pendingId) return;
      mediumHaptic();
      setPendingId(match.id);

      const sport_id = match.sport?.id ?? 'unknown';
      const sport_name = match.sport?.name ?? 'unknown';
      const is_auto_generated = match.is_auto_generated ?? false;
      const fillsMatch = spotsLeft(match) === 1; // joining takes the last spot

      try {
        const result = await joinMatch(match.id, playerId);
        setOutcomes(prev => ({ ...prev, [match.id]: result.status }));
        successHaptic();
        promptNotificationsAfterJoin();

        if (result.status === 'joined') {
          Analytics.matchJoined({
            match_id: match.id,
            sport_id,
            sport_name,
            is_auto_generated,
            discovery_source: discoverySource,
          });
          if (fillsMatch) {
            Analytics.matchFilled({
              match_id: match.id,
              sport_id,
              sport_name,
              format: match.format ?? 'unknown',
              is_auto_generated,
              discovery_source: discoverySource,
            });
          }
          toast.success(t('matchActions.joinSuccess'));
        } else if (result.status === 'waitlisted') {
          Analytics.waitlistJoined({ match_id: match.id, sport_id, sport_name });
          toast.success(t('matchActions.waitlistSuccess'));
        } else {
          Analytics.matchJoinRequested({
            match_id: match.id,
            sport_id,
            sport_name,
            is_auto_generated,
            discovery_source: discoverySource,
          });
          toast.success(t('matchActions.requestSent'));
        }

        qc.invalidateQueries({ queryKey: matchKeys.lists() });
      } catch (err) {
        const message = (err as Error)?.message ?? '';
        // A re-tap on a match the player already joined/requested (e.g. before
        // the CTA had visibly flipped) is not a real failure — reflect the state
        // the join would have produced instead of buzzing an error.
        if (message === 'You are already in this match') {
          setOutcomes(prev => ({
            ...prev,
            [match.id]: match.join_mode === 'request' ? 'requested' : 'joined',
          }));
        } else {
          errorHaptic();
          const text = rpcErrorMessage(err, t, 'common.rpcErrors.generic', {
            GENDER_MISMATCH: 'matchActions.genderMismatch',
            MATCH_FULL: 'matchActions.matchFull',
            MATCH_UNAVAILABLE: 'matchActions.matchUnavailable',
          });
          if (notifyError) notifyError(text);
          else toast.error(text);
        }
      } finally {
        setPendingId(null);
      }
    },
    [playerId, pendingId, qc, toast, t, discoverySource, notifyError]
  );

  return { join, outcomes, pendingId };
}
