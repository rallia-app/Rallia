import { supabase } from '../supabase';

/**
 * The market whose outline covers a point, or null outside every market.
 * Same rule the server uses to scope discovery lists (derive_market_id).
 */
export async function getMarketIdForPoint(
  latitude: number,
  longitude: number
): Promise<string | null> {
  const { data, error } = await supabase.rpc('derive_market_id', {
    p_location: `SRID=4326;POINT(${longitude} ${latitude})`,
  });
  if (error) throw new Error(error.message);
  return data ?? null;
}

export interface MarketSummary {
  id: string;
  slug: string;
  name: string;
}

export async function getMarket(marketId: string): Promise<MarketSummary | null> {
  const { data, error } = await supabase
    .from('market')
    .select('id, slug, name')
    .eq('id', marketId)
    .maybeSingle();
  if (error) throw new Error(error.message);
  return data;
}
