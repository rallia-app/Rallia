const mockRpc = jest.fn();
const mockCreateSignedUrls = jest.fn();
const mockFrom = jest.fn(() => ({ createSignedUrls: mockCreateSignedUrls }));

jest.mock('../supabase', () => ({
  supabase: {
    rpc: (...args: unknown[]) => mockRpc(...args),
    storage: { from: (...args: unknown[]) => mockFrom(...(args as [])) },
  },
}));

import { getPlayerReports } from './moderationService';

const PUBLIC = 'https://project.example/storage/v1/object/public/report-evidence';
const report = (id: string, evidence_urls: string[] | null) => ({ id, evidence_urls });

describe('photos of a player report', () => {
  beforeEach(() => jest.clearAllMocks());

  it('turns saved public addresses into links that expire', async () => {
    mockRpc.mockResolvedValue({
      data: [
        report('1', [`${PUBLIC}/player/a.jpg`, `${PUBLIC}/player/b.jpg?v=1`]),
        report('2', []),
      ],
      error: null,
    });
    mockCreateSignedUrls.mockResolvedValue({
      data: [
        { path: 'player/a.jpg', signedUrl: 'signed-a', error: null },
        { path: 'player/b.jpg', signedUrl: 'signed-b', error: null },
      ],
      error: null,
    });

    const reports = await getPlayerReports();

    expect(mockFrom).toHaveBeenCalledWith('report-evidence');
    expect(mockCreateSignedUrls).toHaveBeenCalledTimes(1);
    expect(mockCreateSignedUrls).toHaveBeenCalledWith(['player/a.jpg', 'player/b.jpg'], 3600);
    expect(reports.map(r => r.evidence_urls)).toEqual([['signed-a', 'signed-b'], []]);
  });

  it('keeps the report and marks a photo that cannot be opened', async () => {
    mockRpc.mockResolvedValue({
      data: [report('1', [`${PUBLIC}/player/a.jpg`, 'https://elsewhere.example/x.jpg'])],
      error: null,
    });
    mockCreateSignedUrls.mockResolvedValue({
      data: [{ path: 'player/a.jpg', signedUrl: null, error: 'not found' }],
      error: null,
    });
    expect((await getPlayerReports())[0].evidence_urls).toEqual([null, null]);
  });

  it('still lists the reports when the storage does not answer, or when there is no photo', async () => {
    mockRpc.mockResolvedValue({ data: [report('1', [`${PUBLIC}/player/a.jpg`])], error: null });
    mockCreateSignedUrls.mockResolvedValue({ data: null, error: new Error('down') });
    expect((await getPlayerReports())[0].evidence_urls).toEqual([null]);

    mockRpc.mockResolvedValue({ data: [report('2', null)], error: null });
    mockCreateSignedUrls.mockClear();
    expect((await getPlayerReports())[0].evidence_urls).toEqual([]);
    expect(mockCreateSignedUrls).not.toHaveBeenCalled();
  });
});
