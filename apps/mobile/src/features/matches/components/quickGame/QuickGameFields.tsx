/**
 * QuickGameFields - the quick game form body (sport, day, time, duration,
 * court, format, inferred summary). The host screen owns scrolling and the
 * submit button.
 */

import React from 'react';
import { Platform, ScrollView, StyleSheet, View } from 'react-native';
import DateTimePicker from '@react-native-community/datetimepicker';
import { Ionicons } from '@expo/vector-icons';
import { SelectableChip, Text } from '@rallia/shared-components';
import { spacingPixels, radiusPixels, primary, base } from '@rallia/design-system';
import { lightHaptic, selectionHaptic } from '@rallia/shared-utils';

import { SportIcon } from '#/components/SportIcon';
import { useThemeStyles, useTranslation } from '#/hooks';

import { QUICK_GAME_DURATIONS, startOfToday, type QuickGameForm } from './useQuickGameForm';

interface QuickGameFieldsProps {
  form: QuickGameForm;
}

export function QuickGameFields({ form }: QuickGameFieldsProps) {
  const { colors, isDark } = useThemeStyles();
  const { t } = useTranslation();
  const accent = isDark ? primary[500] : primary[600];

  return (
    <>
      {form.canPickSport ? (
        <View style={styles.section}>
          <Text size="sm" weight="semibold" color={colors.textSecondary} style={styles.label}>
            {t('quickGame.sheet.sportLabel')}
          </Text>
          <ScrollView
            horizontal
            showsHorizontalScrollIndicator={false}
            contentContainerStyle={styles.strip}
          >
            {form.userSports.map(sp => {
              const active = sp.id === form.sportId;
              return (
                <SelectableChip
                  key={sp.id}
                  label={sp.display_name}
                  selected={active}
                  accentColor={accent}
                  icon={
                    <SportIcon
                      sportName={sp.name}
                      size={16}
                      color={active ? base.white : colors.textMuted}
                    />
                  }
                  onPress={() => {
                    void selectionHaptic();
                    form.chooseSport(sp.id);
                  }}
                />
              );
            })}
          </ScrollView>
        </View>
      ) : null}

      {/* Day */}
      <View style={styles.section}>
        <Text size="sm" weight="semibold" color={colors.textSecondary} style={styles.label}>
          {t('quickGame.sheet.dayLabel')}
        </Text>
        <ScrollView
          horizontal
          showsHorizontalScrollIndicator={false}
          contentContainerStyle={styles.strip}
        >
          {form.dayOptions.map(day => (
            <SelectableChip
              key={day.key}
              label={day.label}
              selected={day.key === form.dateKey}
              accentColor={accent}
              onPress={() => form.selectDay(day.key)}
            />
          ))}
          <SelectableChip
            variant="ghost"
            label={t('quickGame.sheet.otherDay')}
            icon={<Ionicons name="calendar-outline" size={16} color={colors.textMuted} />}
            onPress={() => {
              void lightHaptic();
              form.toggleDatePicker();
            }}
          />
        </ScrollView>
        {form.showDatePicker ? (
          <DateTimePicker
            value={form.dateValue}
            mode="date"
            display={Platform.OS === 'ios' ? 'inline' : 'default'}
            minimumDate={startOfToday()}
            onChange={form.changeDate}
            themeVariant={isDark ? 'dark' : 'light'}
          />
        ) : null}
      </View>

      {/* Time */}
      <View style={styles.section}>
        <Text size="sm" weight="semibold" color={colors.textSecondary} style={styles.label}>
          {t('quickGame.sheet.timeLabel')}
        </Text>
        <ScrollView
          horizontal
          showsHorizontalScrollIndicator={false}
          contentContainerStyle={styles.strip}
        >
          {form.hourOptions.map(hour => (
            <SelectableChip
              key={hour.value}
              label={hour.label}
              selected={hour.value === form.startTime}
              accentColor={accent}
              onPress={() => form.selectHour(hour.value)}
            />
          ))}
          <SelectableChip
            variant="ghost"
            label={t('quickGame.sheet.otherTime')}
            icon={<Ionicons name="time-outline" size={16} color={colors.textMuted} />}
            onPress={() => {
              void lightHaptic();
              form.toggleTimePicker();
            }}
          />
        </ScrollView>
        {form.showTimePicker ? (
          <DateTimePicker
            value={form.timeValue}
            mode="time"
            display={Platform.OS === 'ios' ? 'spinner' : 'default'}
            minuteInterval={5}
            onChange={form.changeTime}
            themeVariant={isDark ? 'dark' : 'light'}
          />
        ) : null}
      </View>

      {/* How long */}
      <View style={styles.section}>
        <Text size="sm" weight="semibold" color={colors.textSecondary} style={styles.label}>
          {t('quickGame.sheet.durationLabel')}
        </Text>
        <View style={styles.strip}>
          {QUICK_GAME_DURATIONS.map(value => (
            <SelectableChip
              key={value}
              label={t(`matchCreation.duration.${value}`)}
              selected={form.effectiveDuration === value}
              accentColor={accent}
              onPress={() => {
                void selectionHaptic();
                form.setDuration(value);
              }}
            />
          ))}
        </View>
      </View>

      {/* Where: TBD first, then the player's own relevant courts. */}
      <View style={styles.section}>
        <Text size="sm" weight="semibold" color={colors.textSecondary} style={styles.label}>
          {t('quickGame.sheet.whereLabel')}
        </Text>
        <ScrollView
          horizontal
          showsHorizontalScrollIndicator={false}
          contentContainerStyle={styles.strip}
        >
          <SelectableChip
            label={t('quickGame.sheet.placeTbd')}
            selected={!form.selectedFacility}
            accentColor={accent}
            icon={
              <Ionicons
                name="help-circle-outline"
                size={15}
                color={!form.selectedFacility ? base.white : colors.textMuted}
              />
            }
            onPress={() => {
              void selectionHaptic();
              form.setSelectedFacility(null);
            }}
          />
          {form.facilityOptions.map(facility => {
            const active = facility.id === form.selectedFacility?.id;
            return (
              <SelectableChip
                key={facility.id}
                label={facility.name}
                selected={active}
                accentColor={accent}
                icon={
                  <Ionicons
                    name="location-outline"
                    size={15}
                    color={active ? base.white : colors.textMuted}
                  />
                }
                onPress={() => {
                  void selectionHaptic();
                  form.setSelectedFacility(facility);
                }}
              />
            );
          })}
        </ScrollView>
      </View>

      {/* Format */}
      <View style={styles.section}>
        <Text size="sm" weight="semibold" color={colors.textSecondary} style={styles.label}>
          {t('quickGame.sheet.formatLabel')}
        </Text>
        <View style={styles.strip}>
          <SelectableChip
            label={t('quickGame.sheet.singles')}
            selected={form.format === 'singles'}
            accentColor={accent}
            icon={
              <Ionicons
                name="person-outline"
                size={15}
                color={form.format === 'singles' ? base.white : colors.textMuted}
              />
            }
            onPress={() => {
              void selectionHaptic();
              form.setFormat('singles');
            }}
          />
          <SelectableChip
            label={t('quickGame.sheet.doubles')}
            selected={form.format === 'doubles'}
            accentColor={accent}
            icon={
              <Ionicons
                name="people-outline"
                size={15}
                color={form.format === 'doubles' ? base.white : colors.textMuted}
              />
            }
            onPress={() => {
              void selectionHaptic();
              form.setFormat('doubles');
            }}
          />
        </View>
      </View>

      {/* What we filled in for them. Shown, never hidden. */}
      <View style={[styles.summary, { backgroundColor: colors.buttonInactive }]}>
        <Ionicons name="sparkles-outline" size={16} color={colors.textMuted} />
        <Text size="xs" color={colors.textMuted} style={styles.summaryText}>
          {form.summary}
        </Text>
      </View>
    </>
  );
}

const styles = StyleSheet.create({
  section: {
    marginBottom: spacingPixels[5],
  },
  label: {
    marginBottom: spacingPixels[2],
  },
  strip: {
    flexDirection: 'row',
    gap: spacingPixels[2],
    paddingRight: spacingPixels[2],
  },
  summary: {
    flexDirection: 'row',
    alignItems: 'center',
    gap: spacingPixels[2],
    paddingHorizontal: spacingPixels[3],
    paddingVertical: spacingPixels[2.5],
    borderRadius: radiusPixels.lg,
  },
  summaryText: {
    flex: 1,
  },
});

export default QuickGameFields;
