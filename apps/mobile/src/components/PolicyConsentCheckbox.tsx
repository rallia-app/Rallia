/**
 * PolicyConsentCheckbox
 *
 * Shared consent-checkbox card (icon-circle badge + bordered, checked-tint
 * card with an inline policy link) used by both the onboarding wizard's
 * ConsentStep (new signups) and the standalone re-consent gate screen
 * (existing users, on a policy version bump) — one place for the visual
 * language and copy behavior instead of two forks.
 */

import React from 'react';
import { View, StyleSheet, TouchableOpacity, Linking } from 'react-native';
import { Ionicons } from '@expo/vector-icons';
import { Text, Button } from '@rallia/shared-components';
import { primary, spacingPixels, radiusPixels } from '@rallia/design-system';

export interface PolicyConsentColors {
  text: string;
  textSecondary: string;
  textMuted: string;
  buttonActive: string;
  inputBackground: string;
  inputBorder: string;
}

export interface PolicyConsentTint {
  iconColor: string;
  iconBackgroundColor: string;
  checkedTint: string;
}

export function getPolicyConsentTint(isDark: boolean): PolicyConsentTint {
  return {
    iconColor: isDark ? primary[400] : primary[600],
    iconBackgroundColor: isDark ? `${primary[400]}20` : `${primary[600]}15`,
    checkedTint: isDark ? `${primary[400]}1a` : `${primary[600]}0d`,
  };
}

export function PolicyConsentIconBadge({ isDark }: { isDark: boolean }) {
  const { iconColor, iconBackgroundColor } = getPolicyConsentTint(isDark);
  return (
    <View style={[styles.iconCircle, { backgroundColor: iconBackgroundColor }]}>
      <Ionicons name="shield-checkmark-outline" size={28} color={iconColor} />
    </View>
  );
}

interface PolicyConsentCheckboxProps {
  checked: boolean;
  onToggle: () => void;
  prefix: string;
  linkLabel: string;
  suffix: string;
  url: string;
  colors: PolicyConsentColors;
  checkedTint: string;
  /**
   * Optional SECOND link, for one tick covering two documents (paid event
   * entry: conditions générales + décharge). Reads
   * `prefix [linkLabel] middle [secondLinkLabel] suffix`. Omit all three and
   * the card renders exactly as the single-link form it has always been.
   */
  middle?: string;
  secondLinkLabel?: string;
  secondUrl?: string;
}

export const PolicyConsentCheckbox: React.FC<PolicyConsentCheckboxProps> = ({
  checked,
  onToggle,
  prefix,
  linkLabel,
  suffix,
  url,
  colors,
  checkedTint,
  middle,
  secondLinkLabel,
  secondUrl,
}) => (
  <TouchableOpacity
    style={[
      styles.consentCard,
      {
        backgroundColor: checked ? checkedTint : colors.inputBackground,
        borderColor: checked ? colors.buttonActive : colors.inputBorder,
      },
    ]}
    onPress={onToggle}
    activeOpacity={0.7}
    accessibilityRole="checkbox"
    accessibilityState={{ checked }}
    accessibilityLabel={`${prefix}${linkLabel}${middle ?? ''}${secondLinkLabel ?? ''}${suffix}`}
  >
    <Ionicons
      name={checked ? 'checkbox' : 'square-outline'}
      size={22}
      color={checked ? colors.buttonActive : colors.textMuted}
      style={styles.consentCheckboxIcon}
    />
    {/* Links live in the buttons below so a tap on the sentence only toggles. */}
    <View style={styles.consentBody}>
      <Text size="sm" color={colors.textSecondary} style={styles.consentText}>
        {prefix}
        <Text size="sm" weight="semibold" color={colors.text}>
          {linkLabel}
        </Text>
        {secondLinkLabel && secondUrl ? (
          <>
            {middle}
            <Text size="sm" weight="semibold" color={colors.text}>
              {secondLinkLabel}
            </Text>
          </>
        ) : null}
        {suffix}
      </Text>
      <View style={styles.linksRow}>
        <Button
          variant="link"
          size="xs"
          onPress={() => void Linking.openURL(url)}
          rightIcon={<Ionicons name="open-outline" size={12} color={primary[500]} />}
        >
          {linkLabel}
        </Button>
        {secondLinkLabel && secondUrl ? (
          <Button
            variant="link"
            size="xs"
            onPress={() => void Linking.openURL(secondUrl)}
            rightIcon={<Ionicons name="open-outline" size={12} color={primary[500]} />}
          >
            {secondLinkLabel}
          </Button>
        ) : null}
      </View>
    </View>
  </TouchableOpacity>
);

const styles = StyleSheet.create({
  iconCircle: {
    width: 56,
    height: 56,
    borderRadius: radiusPixels.full,
    alignItems: 'center',
    justifyContent: 'center',
    alignSelf: 'center',
    marginBottom: spacingPixels[4],
  },
  consentCard: {
    flexDirection: 'row',
    alignItems: 'flex-start',
    padding: spacingPixels[4],
    borderRadius: radiusPixels.lg,
    borderWidth: 1.5,
  },
  consentCheckboxIcon: {
    marginRight: spacingPixels[3],
    marginTop: 1,
  },
  consentBody: {
    flex: 1,
  },
  consentText: {
    lineHeight: 20,
  },
  linksRow: {
    flexDirection: 'row',
    flexWrap: 'wrap',
    columnGap: spacingPixels[4],
    marginTop: spacingPixels[1],
  },
});

export default PolicyConsentCheckbox;
