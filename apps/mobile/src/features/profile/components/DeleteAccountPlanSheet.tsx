/** Last step of an account deletion that touches events or money: every consequence, with its amount. */

import { StyleSheet, View } from 'react-native';
import ActionSheet, { ScrollView, SheetManager, SheetProps } from 'react-native-actions-sheet';
import { Button, Text } from '@rallia/shared-components';
import { radiusPixels, spacingPixels } from '@rallia/design-system';
import { accountDeletionLines, needsPayoutSetup } from '@rallia/shared-utils';

import { useThemeStyles, useTranslation } from '#/hooks';

const SHEET = 'delete-account-plan';

export function DeleteAccountPlanSheet({ payload }: SheetProps<'delete-account-plan'>) {
  const { colors } = useThemeStyles();
  const { t, locale } = useTranslation();
  if (!payload) return null;
  const { plan, changed, onConfirm, onSetUpPayouts } = payload;

  const leaveFor = (next?: () => void) => {
    void SheetManager.hide(SHEET).then(() => next?.());
  };

  return (
    <ActionSheet
      gestureEnabled
      containerStyle={[styles.sheet, { backgroundColor: colors.cardBackground }]}
      indicatorStyle={[styles.indicator, { backgroundColor: colors.border }]}
    >
      <View style={[styles.header, { borderBottomColor: colors.border }]}>
        <Text size="lg" weight="semibold" color={colors.text}>
          {t('settings.deleteAccountPlan.title')}
        </Text>
      </View>

      <ScrollView style={styles.body} contentContainerStyle={styles.bodyContent}>
        <Text size="sm" weight="semibold" color={colors.text}>
          {t(changed ? 'settings.deleteAccountPlan.changed' : 'settings.deleteAccountPlan.intro')}
        </Text>
        {accountDeletionLines(plan, locale).map((line, i) => (
          <Text key={i} size="sm" color={colors.textMuted}>
            {t(`settings.deleteAccountPlan.${line.key}`, line.params)}
          </Text>
        ))}
      </ScrollView>

      <View style={[styles.footer, { borderTopColor: colors.border }]}>
        {needsPayoutSetup(plan) ? (
          <Button
            variant="primary"
            onPress={() => leaveFor(onSetUpPayouts)}
            testID="delete-account-set-up-payouts"
          >
            {t('settings.deleteAccountPlan.setUpPayouts')}
          </Button>
        ) : null}
        <Button
          variant={needsPayoutSetup(plan) ? 'outline' : 'primary'}
          destructive
          onPress={() => leaveFor(onConfirm)}
          testID="delete-account-confirm"
        >
          {t('settings.deleteAccountConfirmButton')}
        </Button>
        <Button variant="ghost" onPress={() => leaveFor()}>
          {t('common.cancel')}
        </Button>
      </View>
    </ActionSheet>
  );
}

const styles = StyleSheet.create({
  sheet: {
    borderTopLeftRadius: radiusPixels['2xl'],
    borderTopRightRadius: radiusPixels['2xl'],
  },
  indicator: {
    width: spacingPixels[10],
    height: spacingPixels[1],
    borderRadius: radiusPixels.full,
    alignSelf: 'center',
  },
  header: {
    alignItems: 'center',
    padding: spacingPixels[4],
    borderBottomWidth: 1,
  },
  body: {
    maxHeight: 420,
  },
  bodyContent: {
    padding: spacingPixels[4],
    gap: spacingPixels[3],
  },
  footer: {
    padding: spacingPixels[4],
    borderTopWidth: 1,
    gap: spacingPixels[2],
  },
});
