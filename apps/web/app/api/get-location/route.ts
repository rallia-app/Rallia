import { NextRequest, NextResponse } from 'next/server';

function coordinate(value: string | null): number | null {
  const parsed = value ? Number(value) : NaN;
  return Number.isFinite(parsed) ? parsed : null;
}

/** Approximate position of the visitor, read from the headers our own host (Vercel) adds. */
export function GET(request: NextRequest) {
  return NextResponse.json({
    countryCode: request.headers.get('x-vercel-ip-country'),
    latitude: coordinate(request.headers.get('x-vercel-ip-latitude')),
    longitude: coordinate(request.headers.get('x-vercel-ip-longitude')),
  });
}
