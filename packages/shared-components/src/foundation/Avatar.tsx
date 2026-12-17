import React, { useEffect, useState } from 'react';
import { Image, StyleSheet, View } from 'react-native';
import type { StyleProp, ViewStyle } from 'react-native';
import { Ionicons } from '@expo/vector-icons';
import { accent, neutral, primary, secondary } from '@rallia/design-system';
import { useThemeStyles } from '@rallia/shared-hooks';
import { getProfilePictureUrl } from '@rallia/shared-utils';

import { Text } from './Text';

const PALETTES = [primary, secondary, accent] as const;

export interface AvatarProps {
  /** Raw `profile_picture_url`; normalized here. */
  uri?: string | null;
  /** Full name used for the initials fallback. */
  name?: string | null;
  /** Stable key (player id) that picks the fallback tint; defaults to the name. */
  seed?: string | null;
  /** Diameter in px. */
  size?: number;
  style?: StyleProp<ViewStyle>;
  accessibilityLabel?: string;
}

export function getInitials(name: string | null | undefined): string {
  const parts = (name ?? '').trim().split(/\s+/).filter(Boolean);
  if (parts.length === 0) return '';
  const first = Array.from(parts[0])[0] ?? '';
  const last = parts.length > 1 ? (Array.from(parts[parts.length - 1])[0] ?? '') : '';
  return (first + last).toLocaleUpperCase();
}

function paletteFor(seed: string) {
  let hash = 0;
  for (let i = 0; i < seed.length; i++) {
    hash = (hash << 5) - hash + seed.charCodeAt(i);
    hash |= 0;
  }
  return PALETTES[Math.abs(hash) % PALETTES.length];
}

export const Avatar: React.FC<AvatarProps> = ({
  uri,
  name,
  seed,
  size = 40,
  style,
  accessibilityLabel,
}) => {
  const { isDark } = useThemeStyles();
  const resolved = getProfilePictureUrl(uri);
  const [failed, setFailed] = useState(false);
  useEffect(() => setFailed(false), [resolved]);

  const initials = getInitials(name);
  const palette = paletteFor(seed || name || '');
  const showImage = !!resolved && !failed;
  const circle = { width: size, height: size, borderRadius: size / 2 };
  const background = initials
    ? isDark
      ? palette[900]
      : palette[100]
    : isDark
      ? neutral[700]
      : neutral[200];

  return (
    <View
      style={[styles.base, circle, { backgroundColor: background }, style]}
      accessibilityLabel={accessibilityLabel ?? name ?? undefined}
    >
      {showImage ? (
        <Image source={{ uri: resolved }} style={circle} onError={() => setFailed(true)} />
      ) : initials ? (
        <Text
          weight="semibold"
          color={isDark ? palette[200] : palette[700]}
          style={{ fontSize: Math.round(size * 0.4), lineHeight: Math.round(size * 0.5) }}
          numberOfLines={1}
          allowFontScaling={false}
        >
          {initials}
        </Text>
      ) : (
        <Ionicons
          name="person"
          size={Math.round(size * 0.5)}
          color={isDark ? neutral[300] : neutral[500]}
        />
      )}
    </View>
  );
};

const styles = StyleSheet.create({
  base: {
    alignItems: 'center',
    justifyContent: 'center',
    overflow: 'hidden',
  },
});
