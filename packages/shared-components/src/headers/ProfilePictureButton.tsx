import React, { useCallback, useRef } from 'react';
import { TouchableOpacity, StyleSheet } from 'react-native';
import { useNavigation, useFocusEffect } from '@react-navigation/native';
import type { NavigationProp, ParamListBase } from '@react-navigation/native';
import { useProfile } from '@rallia/shared-hooks';
import { lightHaptic, getHumanName } from '@rallia/shared-utils';
import { spacingPixels } from '@rallia/design-system';
import { Avatar } from '../foundation/Avatar';

interface ProfilePictureButtonProps {
  size?: number;
  /** Optional custom onPress handler. If provided, this will be used instead of default navigation. */
  onPress?: () => void;
  /** @deprecated Theme is read internally; kept for backwards compatibility. */
  isDark?: boolean;
}

const ProfilePictureButton: React.FC<ProfilePictureButtonProps> = ({ size = 28, onPress }) => {
  const navigation = useNavigation<NavigationProp<ParamListBase>>();
  const { profile, refetch } = useProfile();

  // Refetch profile when the screen comes into focus, at most once per
  // 5 minutes. Unthrottled, every tab switch/back-navigation fired a profile
  // fetch whose loading-state flips re-rendered every ProfileContext consumer
  // mid-transition. In-app edits update the context directly, so the focus
  // refetch only exists to catch cross-device changes.
  const lastFocusRefetchRef = useRef(0);
  useFocusEffect(
    useCallback(() => {
      const now = Date.now();
      if (now - lastFocusRefetchRef.current < 5 * 60 * 1000) return;
      lastFocusRefetchRef.current = now;
      refetch();
    }, [refetch])
  );

  const handlePress = () => {
    lightHaptic();
    if (onPress) {
      onPress();
    } else {
      navigation.navigate('UserProfile');
    }
  };

  return (
    <TouchableOpacity style={styles.button} onPress={handlePress}>
      <Avatar
        uri={profile?.profile_picture_url}
        name={getHumanName(profile, '')}
        seed={profile?.id}
        size={size}
      />
    </TouchableOpacity>
  );
};

const styles = StyleSheet.create({
  button: {
    padding: spacingPixels[1],
    marginLeft: spacingPixels[2],
  },
});

export default ProfilePictureButton;
