import { Directory, File, Paths } from 'expo-file-system';
import { Platform } from 'react-native';
import { Logger } from './logger';

const EXPORT_FOLDER = 'exports';
const PRINT_FOLDER = 'Print';
/** Files older app versions left at the root of the cache. */
const OLD_EXPORT = /^(users_export|audit_log_export)_.*\.(csv|json|pdf)$/;
/** Android hands the file over after the share sheet closes. */
const ANDROID_READ_TIME_MS = 2 * 60 * 1000;

let pendingErase: ReturnType<typeof setTimeout> | null = null;

export function newExportFile(filename: string): File {
  const folder = new Directory(Paths.cache, EXPORT_FOLDER);
  folder.create({ intermediates: true, idempotent: true });
  return new File(folder, filename);
}

/** Erase every exported list still on the phone. */
export function eraseExportedFiles(): void {
  if (pendingErase) clearTimeout(pendingErase);
  pendingErase = null;
  try {
    for (const name of [EXPORT_FOLDER, PRINT_FOLDER]) {
      const folder = new Directory(Paths.cache, name);
      if (folder.exists) folder.delete();
    }
    for (const entry of new Directory(Paths.cache).list()) {
      if (entry instanceof File && OLD_EXPORT.test(entry.name)) entry.delete();
    }
  } catch (error) {
    Logger.error('Failed to erase exported files', error as Error);
  }
}

/** Once shared: at once on iOS, after the receiving app has read the file on Android. */
export function eraseSharedExport(): void {
  if (Platform.OS === 'android') {
    if (pendingErase) clearTimeout(pendingErase);
    pendingErase = setTimeout(eraseExportedFiles, ANDROID_READ_TIME_MS);
    return;
  }
  eraseExportedFiles();
}
