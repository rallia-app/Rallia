import LocaleToggle from '@/components/locale-toggle';
import { ModeToggle } from '@/components/mode-toggle';
import ThemeLogo from '@/components/theme-logo';

export default function CoachLayout({ children }: { children: React.ReactNode }) {
  return (
    <div className="min-h-screen bg-background">
      <header className="flex items-center justify-between px-4 py-4 sm:px-6">
        <ThemeLogo width={104} height={31} href="/coach" />
        <div className="flex items-center gap-2">
          <LocaleToggle />
          <ModeToggle />
        </div>
      </header>
      <main className="mx-auto w-full max-w-2xl px-4 pb-16 pt-4 sm:px-6">{children}</main>
    </div>
  );
}
