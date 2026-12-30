jest.mock('../supabase', () => ({ supabase: {} }));

import { uploadReportPhotos } from './reportService';

const stored = (uri: string) => ({ url: `https://files.example/${uri}` });

describe('uploadReportPhotos', () => {
  it('reports nothing missing when every photo is stored', async () => {
    const uploaded = new Map<string, string>();
    expect(await uploadReportPhotos(['a', 'b'], uploaded, async uri => stored(uri))).toEqual([]);
    expect([...uploaded.keys()].sort()).toEqual(['a', 'b']);
  });

  it('names the photos that failed, whether the upload answers with no link or throws', async () => {
    const uploaded = new Map<string, string>();
    const failed = await uploadReportPhotos(['a', 'b', 'c'], uploaded, async uri => {
      if (uri === 'b') return { url: null };
      if (uri === 'c') throw new Error('offline');
      return stored(uri);
    });
    expect(failed).toEqual(['b', 'c']);
    expect([...uploaded.keys()]).toEqual(['a']);
  });

  it('sends only the missing photos again on a retry', async () => {
    const uploaded = new Map([['a', 'https://files.example/a']]);
    const upload = jest.fn(async (uri: string) => stored(uri));
    expect(await uploadReportPhotos(['a', 'b'], uploaded, upload)).toEqual([]);
    expect(upload.mock.calls).toEqual([['b']]);
  });
});
