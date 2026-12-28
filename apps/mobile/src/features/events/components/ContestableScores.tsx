import React from 'react';
import { Alert, StyleSheet, View, type StyleProp, type ViewStyle } from 'react-native';
import { Callout, useToast } from '@rallia/shared-components';
import { spacingPixels } from '@rallia/design-system';
import { useAuth, useContestableScores, useContestEventScore } from '@rallia/shared-hooks';
import type { ScoredEventKind } from '@rallia/shared-services';
import { errorHaptic, mediumHaptic, successHaptic } from '@rallia/shared-utils';

import { useTranslation } from '#/hooks';
import { rpcErrorMessage } from '#/utils/rpcErrorMessage';

interface ContestableScoresProps {
  kind: ScoredEventKind;
  eventId: string;
  opponentOf: (pairingId: string) => string;
  style?: StyleProp<ViewStyle>;
}

/** Scores the other side entered without a planned game, each with its way to contest it. */
export function ContestableScores({ kind, eventId, opponentOf, style }: ContestableScoresProps) {
  const { t } = useTranslation();
  const toast = useToast();
  const { session } = useAuth();
  const { data: scores = [] } = useContestableScores(kind, eventId, !!session?.user);
  const contest = useContestEventScore(kind, eventId);

  if (scores.length === 0) return null;

  const confirmContest = (pairingId: string) => {
    void mediumHaptic();
    Alert.alert(t('matchDetail.contestScoreTitle'), t('matchDetail.contestScoreBody'), [
      { text: t('common.cancel'), style: 'cancel' },
      {
        text: t('matchDetail.contestScoreCta'),
        style: 'destructive',
        onPress: () => {
          if (contest.isPending) return;
          contest.mutate(pairingId, {
            onSuccess: () => {
              void successHaptic();
              toast.success(t('matchDetail.contestScoreDone'));
            },
            onError: error => {
              void errorHaptic();
              toast.error(
                rpcErrorMessage(error, t, 'matchDetail.contestScoreError', {
                  CONTEST_WINDOW_CLOSED: 'eventScores.contestClosed',
                  PAIRING_ALREADY_ADVANCED: 'eventScores.contestClosed',
                  ORGANIZER_DECISION: 'eventScores.contestClosed',
                  NOT_CONTESTABLE: 'eventScores.contestClosed',
                })
              );
            },
          });
        },
      },
    ]);
  };

  return (
    <View style={[styles.list, style]}>
      {scores.map(({ id, score }) => (
        <Callout
          key={id}
          title={t('eventScores.enteredAgainst', { name: opponentOf(id), score })}
          message={t('eventScores.contestHint')}
          actionLabel={t('matchDetail.contestScore')}
          onActionPress={() => confirmContest(id)}
          testID={`contestable-score-${id}`}
        />
      ))}
    </View>
  );
}

const styles = StyleSheet.create({
  list: { gap: spacingPixels[2] },
});
