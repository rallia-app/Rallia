/** The message box speaks the app's language. */
import { render } from '@testing-library/react';
import i18next from 'i18next';
import { initReactI18next } from 'react-i18next';
import enUS from '@rallia/shared-translations/locales/en-US.json';
import frCA from '@rallia/shared-translations/locales/fr-CA.json';
import type { MessageWithSender } from '@rallia/shared-services';

jest.mock('@expo/vector-icons', () => ({ Ionicons: () => null }));
jest.mock('@rallia/shared-components', () => ({
  Text: jest.requireActual('react-native').Text,
}));
jest.mock('@rallia/design-system', () => ({
  spacingPixels: {},
  fontSizePixels: {},
  primary: {},
  neutral: {},
}));
jest.mock('#/hooks', () => ({
  useThemeStyles: () => ({ colors: {}, isDark: false }),
  useTranslation: jest.requireActual('../../../hooks/useTranslation').useTranslation,
}));

import { MessageInput } from './MessageInput';

const deletedAccount = { id: 'm1', content: 'Salut', sender: null } as unknown as MessageWithSender;

beforeAll(() =>
  i18next.use(initReactI18next).init({
    resources: { 'fr-CA': { translation: frCA }, 'en-US': { translation: enUS } },
    lng: 'fr-CA',
    interpolation: { prefix: '{', suffix: '}', escapeValue: false },
  })
);

it.each([
  ['fr-CA', 'Écris ton message', 'Répondre à Joueur'],
  ['en-US', 'Type your message', 'Replying to Player'],
])('in %s', async (language, placeholder, reply) => {
  await i18next.changeLanguage(language);
  const { getByPlaceholderText, getByText } = render(
    <MessageInput onSend={jest.fn()} replyToMessage={deletedAccount} />
  );
  expect(getByPlaceholderText(placeholder)).toBeTruthy();
  expect(getByText(reply)).toBeTruthy();
});
