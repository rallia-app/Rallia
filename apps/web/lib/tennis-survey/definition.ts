import { z } from 'zod';

export const TENNIS_SURVEY_SLUG = 'montreal-2026';
export const TENNIS_SURVEY_VERSION = 1;

export const YES_NO = ['yes', 'no'] as const;
export const START_INTEREST = ['yes', 'maybe', 'no'] as const;
export const LEVELS = [
  'new',
  'beginner',
  'intermediate',
  'advancedIntermediate',
  'advanced',
] as const;
export const FREQUENCIES = ['lt1', 'once', 'twice', 'threePlus'] as const;
export const LESSON_TYPES = ['private', 'semi', 'group', 'camp'] as const;
export const SPEND = ['lt100', 's100', 's250', 's500', 's1000', 's2500'] as const;
export const FOUND_VIA = [
  'club',
  'municipal',
  'friend',
  'social',
  'search',
  'knownCoach',
  'other',
] as const;
export const DIFFICULTIES = [
  'schedule',
  'area',
  'level',
  'price',
  'compare',
  'partners',
  'response',
  'none',
] as const;
export const NO_LESSON_REASONS = [
  'noNeed',
  'tooExpensive',
  'noFit',
  'noPartners',
  'noTime',
  'didntKnow',
  'other',
] as const;
export const KIDS = ['yes', 'no', 'na'] as const;
export const INTEREST = ['definitely', 'probably', 'maybe', 'unlikely', 'notAtAll'] as const;
export const PRICE_BUCKETS = ['lt20', 'p20', 'p30', 'p40', 'p50'] as const;
export const BEST_OPTIONS = ['privateCoach', 'partnerShare', 'joinGroup', 'none'] as const;

const priceRange = z.object({
  fair: z.enum(PRICE_BUCKETS),
  tooHigh: z.enum(PRICE_BUCKETS),
});

export const AnswersSchema = z.object({
  played: z.enum(YES_NO),
  startInterest: z.enum(START_INTEREST).optional(),
  fsa: z
    .string()
    .regex(/^[A-Z]\d[A-Z]$/)
    .nullable()
    .optional(),
  level: z.enum(LEVELS).optional(),
  frequency: z.enum(FREQUENCIES).optional(),
  paidLessons: z.enum(YES_NO).optional(),
  lessonTypes: z.array(z.enum(LESSON_TYPES)).max(LESSON_TYPES.length).optional(),
  spend: z.enum(SPEND).optional(),
  foundVia: z.enum(FOUND_VIA).optional(),
  difficulties: z.array(z.enum(DIFFICULTIES)).max(DIFFICULTIES.length).optional(),
  noLessonReason: z.enum(NO_LESSON_REASONS).optional(),
  kids: z.enum(KIDS).optional(),
  groupInterest: z.enum(INTEREST).optional(),
  priceSemi: priceRange.optional(),
  priceGroup: priceRange.optional(),
  bestOption: z.enum(BEST_OPTIONS).optional(),
  notify: z.enum(YES_NO).optional(),
});

export type SurveyAnswers = z.infer<typeof AnswersSchema>;

export type ScreenId =
  | 'played'
  | 'startInterest'
  | 'area'
  | 'level'
  | 'frequency'
  | 'paidLessons'
  | 'lessonTypes'
  | 'spend'
  | 'foundVia'
  | 'difficulties'
  | 'noLessonReason'
  | 'kids'
  | 'groupInterest'
  | 'priceSemi'
  | 'priceGroup'
  | 'bestOption'
  | 'notify'
  | 'contact'
  | 'comment';

/**
 * The ordered question screens for the answers given so far. Unanswered branch
 * points assume the longer path, so the progress bar only ever speeds up.
 */
export function screensFor(a: Partial<SurveyAnswers>): ScreenId[] {
  const s: ScreenId[] = ['played'];
  if (a.played === 'no') {
    s.push('startInterest');
    if (a.startInterest === 'no') return [...s, 'kids', 'comment'];
  }
  s.push('area', 'level');
  if (a.played !== 'no') {
    s.push('frequency', 'paidLessons');
    if (a.paidLessons === 'no') s.push('noLessonReason');
    else s.push('lessonTypes', 'spend', 'foundVia', 'difficulties');
  }
  s.push('kids', 'groupInterest');
  if (a.groupInterest !== 'notAtAll') s.push('priceSemi', 'priceGroup');
  s.push('bestOption', 'notify');
  if (a.notify !== 'no') s.push('contact');
  s.push('comment');
  return s;
}

/** Drops answers left over from a branch the respondent backed out of. */
export function pruneAnswers(a: Partial<SurveyAnswers>): Partial<SurveyAnswers> {
  const keep = new Set<string>(screensFor(a));
  const out: Partial<SurveyAnswers> = {};
  for (const [key, value] of Object.entries(a) as [keyof SurveyAnswers, unknown][]) {
    if (keep.has(key === 'fsa' ? 'area' : key)) {
      (out as Record<string, unknown>)[key] = value;
    }
  }
  return out;
}
