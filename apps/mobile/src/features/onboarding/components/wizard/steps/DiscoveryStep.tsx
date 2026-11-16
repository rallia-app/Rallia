/**
 * DiscoveryStep - "How did you hear about us?" inside the signup wizard.
 * Optional: Next with nothing picked skips it. A friend's referral code is
 * entered on the personal-info step that follows.
 */

import React from 'react';
import { View, StyleSheet } from 'react-native';
import { ScrollView as SheetScrollView } from 'react-native-actions-sheet';
import { Ionicons } from '@expo/vector-icons';
import { SelectableChip, Text } from '@rallia/shared-components';
import { spacingPixels } from '@rallia/design-system';
import { selectionHaptic } from '@rallia/shared-utils';
import type { TranslationKey } from '@rallia/shared-translations';

import type { OnboardingFormData } from '#/features/onboarding/hooks/useOnboardingWizard';
import { useThemeStyles, useTranslation } from '#/hooks';
import type { DiscoveryChannelId } from '#/navigation/deepLinkStore';

const CHANNELS: Array<{
  id: DiscoveryChannelId;
  labelKey: TranslationKey;
  icon: keyof typeof Ionicons.glyphMap;
}> = [
  { id: 'friend', labelKey: 'onboarding.discovery.options.friend', icon: 'people-outline' },
  { id: 'social', labelKey: 'onboarding.discovery.options.social', icon: 'logo-instagram' },
  {
    id: 'app_store',
    labelKey: 'onboarding.discovery.options.appStore',
    icon: 'phone-portrait-outline',
  },
  { id: 'event', labelKey: 'onboarding.discovery.options.event', icon: 'document-text-outline' },
  { id: 'search', labelKey: 'onboarding.discovery.options.search', icon: 'search-outline' },
  { id: 'other', labelKey: 'onboarding.discovery.options.other', icon: 'ellipsis-horizontal' },
];

interface DiscoveryStepProps {
  formData: OnboardingFormData;
  onUpdateFormData: (updates: Partial<OnboardingFormData>) => void;
}

export const DiscoveryStep: React.FC<DiscoveryStepProps> = ({ formData, onUpdateFormData }) => {
  const { colors } = useThemeStyles();
  const { t } = useTranslation();

  const handleSelect = (channelId: string) => {
    void selectionHaptic();
    onUpdateFormData({
      acquisitionChannel: formData.acquisitionChannel === channelId ? null : channelId,
    });
  };

  return (
    <SheetScrollView
      style={styles.container}
      contentContainerStyle={styles.contentContainer}
      showsVerticalScrollIndicator={false}
    >
      <Text size="xl" weight="bold" color={colors.text} style={styles.title}>
        {t('onboarding.discovery.title')}
      </Text>
      <Text size="sm" color={colors.textMuted} style={styles.subtitle}>
        {t('onboarding.discovery.subtitle')}
      </Text>

      <View style={styles.chips}>
        {CHANNELS.map(channel => {
          const selected = formData.acquisitionChannel === channel.id;
          return (
            <SelectableChip
              key={channel.id}
              label={t(channel.labelKey)}
              variant="tinted"
              selected={selected}
              onPress={() => handleSelect(channel.id)}
              icon={
                <Ionicons
                  name={channel.icon}
                  size={18}
                  color={selected ? colors.primary : colors.textMuted}
                />
              }
            />
          );
        })}
      </View>
    </SheetScrollView>
  );
};

const styles = StyleSheet.create({
  container: {
    flex: 1,
  },
  contentContainer: {
    padding: spacingPixels[4],
    paddingBottom: spacingPixels[8],
    flexGrow: 1,
  },
  title: {
    textAlign: 'center',
    marginBottom: spacingPixels[2],
  },
  subtitle: {
    textAlign: 'center',
    marginBottom: spacingPixels[6],
    lineHeight: 20,
  },
  chips: {
    flexDirection: 'row',
    flexWrap: 'wrap',
    justifyContent: 'center',
    gap: spacingPixels[3],
  },
});

export default DiscoveryStep;
