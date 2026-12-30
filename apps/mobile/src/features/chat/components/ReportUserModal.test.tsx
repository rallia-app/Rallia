/** After a report is sent, the player sees the confirmation, not the form as if nothing happened. */
import { fireEvent, render, screen, waitFor, within } from '@testing-library/react';

const mockHide = jest.fn();
const mockCreateUserReport = jest.fn().mockResolvedValue(undefined);

jest.mock('react-native-actions-sheet', () => {
  const { View, ScrollView } = jest.requireActual('react-native');
  return {
    __esModule: true,
    default: ({ children }: { children: React.ReactNode }) => (
      <View testID="sheet">{children}</View>
    ),
    ScrollView,
    SheetManager: { hide: (id: string) => mockHide(id) },
  };
});
jest.mock('@expo/vector-icons', () => ({ Ionicons: () => null }));
jest.mock('@rallia/shared-components', () => {
  const { Text, TouchableOpacity } = jest.requireActual('react-native');
  return {
    Text,
    Button: ({ children, onPress }: { children: React.ReactNode; onPress: () => void }) => (
      <TouchableOpacity onPress={onPress}>
        <Text>{children}</Text>
      </TouchableOpacity>
    ),
  };
});
jest.mock('@rallia/design-system', () => ({
  spacingPixels: {},
  radiusPixels: {},
  primary: {},
  status: { warning: {}, error: {} },
}));
jest.mock('@rallia/shared-services', () => ({
  createUserReport: (params: unknown) => mockCreateUserReport(params),
  uploadReportPhotos: jest.fn(),
  REPORT_REASON_LABELS: { harassment: 'harassment', spam: 'spam' },
}));
jest.mock('#/hooks', () => ({
  useThemeStyles: () => ({ colors: {}, isDark: false }),
  useTranslation: () => ({ t: (key: string) => key }),
  useImagePicker: () => ({ pickFromGallery: jest.fn() }),
}));
jest.mock('#/services/imageUpload', () => ({ uploadImage: jest.fn() }));
jest.mock('./ReportSubmittedSuccessModal', () => {
  const { Text } = jest.requireActual('react-native');
  return {
    ReportSubmittedSuccessModal: ({
      visible,
      onClose,
    }: {
      visible: boolean;
      onClose: () => void;
    }) => (visible ? <Text onPress={onClose}>report sent</Text> : null),
  };
});

import { ReportUserActionSheet } from './ReportUserModal';

it('confirms inside the sheet, where iOS can show it, then closes', async () => {
  render(
    <ReportUserActionSheet
      sheetId="report-user"
      payload={{ reporterId: 'a', reportedId: 'b', reportedName: 'Bob', conversationId: 'c' }}
    />
  );
  expect(screen.queryByText('report sent')).toBeNull();

  fireEvent.click(screen.getByText('spam'));
  fireEvent.click(screen.getByText('chat.report.submit'));

  const confirmation = await waitFor(() =>
    within(screen.getByTestId('sheet')).getByText('report sent')
  );
  expect(mockCreateUserReport).toHaveBeenCalledTimes(1);
  expect(mockHide).not.toHaveBeenCalled();

  fireEvent.click(confirmation);
  expect(mockHide).toHaveBeenCalledWith('report-user');
});
