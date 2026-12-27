import { Lock } from 'lucide-react';
import { useTranslations } from 'next-intl';

/** Says that a game is private, and nothing else about it. */
export function PrivateGameNotice() {
  const t = useTranslations('privateGame');
  return (
    <div className="flex flex-col items-center gap-3 text-center">
      <div className="flex size-14 items-center justify-center rounded-full bg-primary/10 text-primary">
        <Lock className="size-6" />
      </div>
      <h1 className="text-2xl font-bold tracking-tight">{t('title')}</h1>
      <p className="max-w-md text-muted-foreground">{t('description')}</p>
    </div>
  );
}
