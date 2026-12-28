/**
 * Format-neutral event surfaces. Tournaments, leagues and the formats the spec
 * still has queued (day round, box league) compose from here rather than from
 * each other.
 */

export { EventListScaffold } from './components/EventListScaffold';
export type { EventListSection } from './components/EventListScaffold';

export { EventCreationWizard } from './components/EventCreationWizard';
export type { EventCreationWizardProps } from './components/EventCreationWizard';
export { ContestableScores } from './components/ContestableScores';
export { EventFormatPicker } from './components/EventFormatPicker';

export {
  EVENT_KINDS,
  TOURNAMENT_EVENT_KINDS,
  EVENT_FORMAT_LABEL_KEY,
  eventKindDescriptor,
  type EventKind,
  type EventEngine,
  type EventKindDescriptor,
} from './eventKinds';
