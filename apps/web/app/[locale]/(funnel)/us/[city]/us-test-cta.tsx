'use client';

import { useEffect, useState } from 'react';
import { useSearchParams } from 'next/navigation';

import { Button } from '@/components/ui/button';
import { Link } from '@/i18n/navigation';
import { usTestCtaClicked } from '@/lib/analytics';
import type { UsTestCity } from '@/lib/us-test/cities';
import { cn } from '@/lib/utils';

// URL params, not cookies: the join page must see them even without marketing consent.
const FORWARDED_PARAMS = [
  'utm_source',
  'utm_medium',
  'utm_campaign',
  'utm_content',
  'utm_term',
  'fbclid',
] as const;

function useForwardedQuery(): Record<string, string> {
  const searchParams = useSearchParams();
  const query: Record<string, string> = {};
  for (const key of FORWARDED_PARAMS) {
    const value = searchParams.get(key);
    if (value) query[key] = value;
  }
  return query;
}

export function UsTestCta({
  city,
  placement,
  label,
  id,
  className,
}: {
  city: UsTestCity;
  placement: 'hero' | 'foot' | 'sticky';
  label: string;
  id?: string;
  className?: string;
}) {
  const query = useForwardedQuery();
  return (
    <Button
      asChild
      size="lg"
      className={cn('h-12 w-full rounded-xl text-base font-semibold', className)}
    >
      <Link
        id={id}
        href={{ pathname: `/us/${city}/join`, query }}
        onClick={() => usTestCtaClicked({ city, placement })}
      >
        {label}
      </Link>
    </Button>
  );
}

/** Bottom bar that keeps the CTA under the thumb while neither inline CTA is on screen. */
export function UsTestStickyCta({
  city,
  label,
  watchIds,
}: {
  city: UsTestCity;
  label: string;
  watchIds: string[];
}) {
  const [show, setShow] = useState(false);

  useEffect(() => {
    const targets = watchIds
      .map(id => document.getElementById(id))
      .filter((el): el is HTMLElement => el !== null);
    if (targets.length === 0) return;
    const visible = new Map<Element, boolean>();
    const observer = new IntersectionObserver(entries => {
      entries.forEach(e => visible.set(e.target, e.isIntersecting));
      setShow(![...visible.values()].some(Boolean));
    });
    targets.forEach(el => observer.observe(el));
    return () => observer.disconnect();
  }, [watchIds]);

  return (
    <div
      inert={!show}
      className={cn(
        'fixed inset-x-0 bottom-0 z-50 border-t bg-background/95 px-6 pt-3 backdrop-blur transition-transform duration-300 ease-out motion-reduce:transition-none',
        'pb-[max(0.75rem,env(safe-area-inset-bottom))]',
        show ? 'translate-y-0' : 'pointer-events-none translate-y-full'
      )}
    >
      <div className="mx-auto max-w-md">
        <UsTestCta city={city} placement="sticky" label={label} />
      </div>
    </div>
  );
}
