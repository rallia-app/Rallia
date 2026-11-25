'use client';

import { Button } from '@/components/ui/button';
import { Link } from '@/i18n/navigation';
import { usTestCtaClicked } from '@/lib/analytics';
import type { UsTestCity } from '@/lib/us-test/cities';
import { cn } from '@/lib/utils';

export function UsTestCta({
  city,
  placement,
  label,
  className,
}: {
  city: UsTestCity;
  placement: 'hero' | 'foot';
  label: string;
  className?: string;
}) {
  return (
    <Button
      asChild
      size="lg"
      className={cn('h-12 w-full rounded-xl text-base font-semibold', className)}
    >
      <Link href={`/us/${city}/join`} onClick={() => usTestCtaClicked({ city, placement })}>
        {label}
      </Link>
    </Button>
  );
}
