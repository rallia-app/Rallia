jest.mock('../supabase', () => ({ supabase: {} }));

import en from '../../../shared-translations/src/locales/en-US.json';
import fr from '../../../shared-translations/src/locales/fr-CA.json';

import { REPORT_REASON_LABELS } from './reportService';

type Tree = { [key: string]: string | Tree };

const read = (tree: unknown, path: string) =>
  path
    .split('.')
    .reduce<
      string | Tree | undefined
    >((node, key) => (typeof node === 'object' ? node[key] : undefined), tree as Tree);

it.each(Object.entries(REPORT_REASON_LABELS))('%s has a text in both languages', (_reason, key) => {
  expect(typeof read(en, key)).toBe('string');
  expect(typeof read(fr, key)).toBe('string');
});
