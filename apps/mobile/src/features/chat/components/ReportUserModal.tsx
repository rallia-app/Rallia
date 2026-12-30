/**
 * ReportUserModal
 * Modal for reporting a user with reason selection and optional description
 */

import React, { useState, useCallback, useRef } from 'react';
import { View, TouchableOpacity, StyleSheet, Alert, TextInput, Image } from 'react-native';
import ActionSheet, { SheetManager, SheetProps, ScrollView } from 'react-native-actions-sheet';
import { Ionicons } from '@expo/vector-icons';
import { Text, Button } from '@rallia/shared-components';
import {
  createUserReport,
  uploadReportPhotos,
  type ReportReason,
  REPORT_REASON_LABELS,
} from '@rallia/shared-services';
import { radiusPixels, primary, status, spacingPixels } from '@rallia/design-system';

import { useThemeStyles, useTranslation, useImagePicker } from '#/hooks';
import { uploadImage } from '#/services/imageUpload';

import { ReportSubmittedSuccessModal } from './ReportSubmittedSuccessModal';

// Report reasons that allow evidence/proof images
const EVIDENCE_REPORT_REASONS: ReportReason[] = [
  'cheating',
  'inappropriate_behavior',
  'harassment',
];

const REPORT_REASONS: ReportReason[] = [
  'inappropriate_behavior',
  'harassment',
  'spam',
  'cheating',
  'other',
];

export function ReportUserActionSheet({ payload }: SheetProps<'report-user'>) {
  const reporterId = payload?.reporterId ?? '';
  const reportedId = payload?.reportedId ?? '';
  const reportedName = payload?.reportedName ?? '';
  const conversationId = payload?.conversationId;

  const { colors, isDark } = useThemeStyles();
  const { t } = useTranslation();

  const [selectedReason, setSelectedReason] = useState<ReportReason | null>(null);
  const [description, setDescription] = useState('');
  const [isSubmitting, setIsSubmitting] = useState(false);
  const [showSuccessModal, setShowSuccessModal] = useState(false);
  const [evidenceImages, setEvidenceImages] = useState<string[]>([]);
  const [isUploadingImages, setIsUploadingImages] = useState(false);
  const uploadedImages = useRef(new Map<string, string>());

  const { pickFromGallery } = useImagePicker();

  // Check if current reason allows evidence images
  const canAddEvidence = selectedReason && EVIDENCE_REPORT_REASONS.includes(selectedReason);

  const handleClose = useCallback(() => {
    setSelectedReason(null);
    setDescription('');
    setEvidenceImages([]);
    uploadedImages.current.clear();
    SheetManager.hide('report-user');
  }, []);

  const handleSuccessModalClose = useCallback(() => {
    setShowSuccessModal(false);
    handleClose();
  }, [handleClose]);

  const handleAddEvidence = useCallback(async () => {
    if (evidenceImages.length >= 3) {
      Alert.alert(t('common.error'), t('chat.report.maxImages'));
      return;
    }

    const result = await pickFromGallery();
    if (result.uri) {
      setEvidenceImages(prev => [...prev, result.uri!]);
    }
  }, [evidenceImages.length, pickFromGallery, t]);

  const handleRemoveEvidence = useCallback((index: number) => {
    setEvidenceImages(prev => prev.filter((_, i) => i !== index));
  }, []);

  const sendReport = async (reason: ReportReason) => {
    const uploadedUrls = evidenceImages
      .map(uri => uploadedImages.current.get(uri))
      .filter((url): url is string => !!url);

    setIsSubmitting(true);
    try {
      await createUserReport({
        reporterId,
        reportedId,
        reason,
        description: description.trim() || undefined,
        conversationId,
        evidenceUrls: uploadedUrls.length > 0 ? uploadedUrls : undefined,
      });

      // Show animated success modal
      setShowSuccessModal(true);
    } catch (error) {
      Alert.alert(
        t('common.error'),
        error instanceof Error ? error.message : t('chat.report.failedToSubmit')
      );
    }
    setIsSubmitting(false);
  };

  const handleSubmit = async () => {
    if (!selectedReason) {
      Alert.alert(t('common.error'), t('chat.report.pleaseSelectReason'));
      return;
    }

    if (evidenceImages.length > 0) {
      setIsSubmitting(true);
      setIsUploadingImages(true);
      const failed = await uploadReportPhotos(evidenceImages, uploadedImages.current, uri =>
        uploadImage(uri, 'report-evidence', reporterId)
      );
      setIsUploadingImages(false);
      setIsSubmitting(false);

      if (failed.length > 0) {
        Alert.alert(
          t('chat.report.photosFailedTitle'),
          t('chat.report.photosFailedMessage', {
            failed: failed.length,
            total: evidenceImages.length,
          }),
          [
            { text: t('common.retry'), onPress: () => void handleSubmit() },
            {
              text: t('chat.report.sendWithoutPhotos'),
              onPress: () => void sendReport(selectedReason),
            },
            { text: t('common.cancel'), style: 'cancel' },
          ]
        );
        return;
      }
    }

    await sendReport(selectedReason);
  };

  return (
    <ActionSheet
      gestureEnabled
      containerStyle={[styles.sheetBackground, { backgroundColor: colors.cardBackground }]}
      indicatorStyle={[styles.handleIndicator, { backgroundColor: colors.border }]}
    >
      <View style={styles.modalContent}>
        {/* Header */}
        <View style={[styles.header, { borderBottomColor: colors.border }]}>
          <Text weight="semibold" size="lg" style={{ color: colors.text }}>
            {t('chat.report.reportUser', { name: reportedName })}
          </Text>
          <TouchableOpacity onPress={handleClose} style={styles.closeButton}>
            <Ionicons name="close-outline" size={24} color={colors.textMuted} />
          </TouchableOpacity>
        </View>

        {/* Scrollable content */}
        <ScrollView
          style={styles.contentContainer}
          contentContainerStyle={styles.scrollContent}
          showsVerticalScrollIndicator={false}
          keyboardShouldPersistTaps="handled"
        >
          {/* Warning text */}
          <View
            style={[
              styles.warningBox,
              {
                backgroundColor: isDark ? 'rgba(245, 158, 11, 0.15)' : 'rgba(245, 158, 11, 0.1)',
              },
            ]}
          >
            <Ionicons name="warning-outline" size={20} color={status.warning.DEFAULT} />
            <Text
              size="sm"
              style={{
                color: isDark ? status.warning.light : status.warning.dark,
                flex: 1,
                marginLeft: 8,
              }}
            >
              {t('chat.report.warningText')}
            </Text>
          </View>

          {/* Reason selection */}
          <Text weight="medium" style={{ color: colors.text, marginBottom: 12, marginTop: 16 }}>
            {t('chat.report.selectReason')}
          </Text>

          {REPORT_REASONS.map(reason => (
            <TouchableOpacity
              key={reason}
              style={[
                styles.reasonOption,
                {
                  backgroundColor:
                    selectedReason === reason
                      ? isDark
                        ? primary[900]
                        : primary[50]
                      : colors.inputBackground,
                  borderColor: selectedReason === reason ? primary[500] : 'transparent',
                },
              ]}
              onPress={() => setSelectedReason(reason)}
              activeOpacity={0.7}
            >
              <Text
                style={{
                  color: selectedReason === reason ? primary[500] : colors.text,
                  flex: 1,
                }}
              >
                {t(REPORT_REASON_LABELS[reason])}
              </Text>
              {selectedReason === reason && (
                <Ionicons name="checkmark-circle-outline" size={20} color={primary[500]} />
              )}
            </TouchableOpacity>
          ))}

          {/* Description input */}
          <Text weight="medium" style={{ color: colors.text, marginBottom: 12, marginTop: 20 }}>
            {t('chat.report.additionalDetails')}
          </Text>
          <TextInput
            style={[
              styles.descriptionInput,
              {
                backgroundColor: colors.inputBackground,
                color: colors.text,
                borderColor: colors.border,
              },
            ]}
            placeholder={t('chat.report.provideContext')}
            placeholderTextColor={colors.textMuted}
            value={description}
            onChangeText={setDescription}
            multiline
            numberOfLines={4}
            maxLength={500}
          />
          <Text size="xs" style={{ color: colors.textMuted, textAlign: 'right', marginTop: 4 }}>
            {description.length}/500
          </Text>

          {/* Photos already added stay visible with any reason: they are sent */}
          {(canAddEvidence || evidenceImages.length > 0) && (
            <View style={styles.evidenceSection}>
              <Text weight="medium" style={{ color: colors.text, marginBottom: 8 }}>
                {t('chat.report.addEvidence')}
              </Text>
              <Text size="xs" style={{ color: colors.textMuted, marginBottom: 12 }}>
                {t(canAddEvidence ? 'chat.report.evidenceHint' : 'chat.report.photosStillSent')}
              </Text>

              {/* Evidence images grid */}
              <View style={styles.evidenceGrid}>
                {evidenceImages.map((uri, index) => (
                  <View key={index} style={styles.evidenceImageContainer}>
                    <Image source={{ uri }} style={styles.evidenceImage} />
                    <TouchableOpacity
                      style={[styles.removeImageButton, { backgroundColor: status.error.DEFAULT }]}
                      onPress={() => handleRemoveEvidence(index)}
                      disabled={isSubmitting}
                      accessibilityRole="button"
                      accessibilityLabel={t('chat.report.removePhoto')}
                    >
                      <Ionicons name="close" size={14} color="#fff" />
                    </TouchableOpacity>
                  </View>
                ))}

                {/* Add image button */}
                {canAddEvidence && evidenceImages.length < 3 && (
                  <TouchableOpacity
                    style={[
                      styles.addEvidenceButton,
                      {
                        backgroundColor: colors.inputBackground,
                        borderColor: colors.border,
                      },
                    ]}
                    onPress={handleAddEvidence}
                    disabled={isSubmitting}
                  >
                    <Ionicons name="camera-outline" size={24} color={colors.textMuted} />
                    <Text size="xs" style={{ color: colors.textMuted, marginTop: 4 }}>
                      {t('chat.report.addPhoto')}
                    </Text>
                  </TouchableOpacity>
                )}
              </View>

              <Text size="xs" style={{ color: colors.textMuted, marginTop: 8 }}>
                {t('chat.report.maxPhotos', { current: evidenceImages.length, max: 3 })}
              </Text>
            </View>
          )}
        </ScrollView>

        {/* Sticky footer */}
        <View style={[styles.footer, { borderTopColor: colors.border }]}>
          <Button
            variant="primary"
            size="lg"
            fullWidth
            destructive
            loading={isSubmitting}
            disabled={!selectedReason || isSubmitting}
            onPress={handleSubmit}
            isDark={isDark}
            leftIcon={
              !isSubmitting ? <Ionicons name="flag-outline" size={18} color="#fff" /> : undefined
            }
          >
            {isSubmitting
              ? isUploadingImages
                ? t('chat.report.uploadingImages')
                : t('common.submitting')
              : t('chat.report.submit')}
          </Button>
        </View>
      </View>

      {/* Inside the sheet: iOS never shows a window opened next to an open one */}
      <ReportSubmittedSuccessModal visible={showSuccessModal} onClose={handleSuccessModalClose} />
    </ActionSheet>
  );
}

// Keep old export for backwards compatibility during migration
export const ReportUserModal = ReportUserActionSheet;

const styles = StyleSheet.create({
  sheetBackground: {
    flex: 1,
    borderTopLeftRadius: radiusPixels['2xl'],
    borderTopRightRadius: radiusPixels['2xl'],
  },
  handleIndicator: {
    width: spacingPixels[10],
    height: 4,
    borderRadius: 4,
    alignSelf: 'center',
  },
  modalContent: {
    flex: 1,
  },
  header: {
    flexDirection: 'row',
    alignItems: 'center',
    justifyContent: 'space-between',
    padding: spacingPixels[4],
    borderBottomWidth: 1,
  },
  closeButton: {
    padding: spacingPixels[1],
  },
  contentContainer: {
    flex: 1,
  },
  scrollContent: {
    padding: spacingPixels[4],
    paddingBottom: spacingPixels[4],
  },
  warningBox: {
    flexDirection: 'row',
    alignItems: 'center',
    padding: 12,
    borderRadius: radiusPixels.md,
  },
  reasonOption: {
    flexDirection: 'row',
    alignItems: 'center',
    padding: 14,
    borderRadius: radiusPixels.md,
    marginBottom: 8,
    borderWidth: 2,
  },
  descriptionInput: {
    borderRadius: radiusPixels.md,
    padding: 12,
    minHeight: 100,
    borderWidth: 1,
    fontSize: 14,
  },
  evidenceSection: {
    marginTop: 20,
  },
  evidenceGrid: {
    flexDirection: 'row',
    flexWrap: 'wrap',
    gap: 12,
  },
  evidenceImageContainer: {
    width: 80,
    height: 80,
    borderRadius: radiusPixels.md,
    overflow: 'hidden',
    position: 'relative',
  },
  evidenceImage: {
    width: '100%',
    height: '100%',
    borderRadius: radiusPixels.md,
  },
  removeImageButton: {
    position: 'absolute',
    top: 4,
    right: 4,
    width: 22,
    height: 22,
    borderRadius: 11,
    alignItems: 'center',
    justifyContent: 'center',
  },
  addEvidenceButton: {
    width: 80,
    height: 80,
    borderRadius: radiusPixels.md,
    borderWidth: 1,
    borderStyle: 'dashed',
    alignItems: 'center',
    justifyContent: 'center',
  },
  footer: {
    padding: spacingPixels[4],
    borderTopWidth: 1,
    paddingBottom: spacingPixels[4],
  },
});
