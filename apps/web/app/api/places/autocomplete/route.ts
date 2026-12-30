import { PLACES_LIMITS, refuseOverLimit } from '@/lib/request-limit';
import { autocompletePlaces } from '@/lib/places/server';
import { shouldUseApiMocks } from '@rallia/shared-utils';
import { mockPlacePredictions } from '@rallia/shared-hooks/src/devMocks/googlePlaces';
import { NextRequest, NextResponse } from 'next/server';

export async function POST(request: NextRequest) {
  try {
    const { input, scope, near } = await request.json();

    if (!input || typeof input !== 'string') {
      return NextResponse.json({ error: 'Input is required' }, { status: 400 });
    }

    const trimmed = input.trim();
    const resolvedScope = scope === 'worldwide' ? 'worldwide' : 'gma';
    const resolvedNear =
      near && Number.isFinite(near.latitude) && Number.isFinite(near.longitude)
        ? { latitude: Number(near.latitude), longitude: Number(near.longitude) }
        : null;
    if (!shouldUseApiMocks()) {
      const refusal = await refuseOverLimit(request, PLACES_LIMITS);
      if (refusal) return refusal;
    }

    const predictions = shouldUseApiMocks()
      ? await mockPlacePredictions(trimmed)
      : await autocompletePlaces(trimmed, resolvedScope, resolvedNear);

    return NextResponse.json({ predictions });
  } catch (error) {
    console.error('Places autocomplete error:', error);
    return NextResponse.json({ error: 'Failed to search places' }, { status: 500 });
  }
}
