// Supabase Edge Function: scan-receipt
//
// Extracts structured bill data from a receipt photo with Google Gemini.
// The Gemini API key lives only here, as a Supabase secret (GEMINI_API_KEY);
// the mobile app never sees it.
//
// Deploy:
//   supabase secrets set GEMINI_API_KEY=<your key>
//   supabase functions deploy scan-receipt
// (or paste this file into Dashboard -> Edge Functions -> New function and
//  add GEMINI_API_KEY under Edge Functions -> Secrets).
//
// JWT verification stays on (the default), so only signed-in users of this
// project can call it.

const GEMINI_MODEL = "gemini-3.5-flash-lite";
const MAX_IMAGE_BYTES = 6 * 1024 * 1024; // decoded size

const ALLOWED_CATEGORIES = [
  "Food & Drinks",
  "Transportation",
  "Entertainment",
  "Shopping",
  "Utilities",
  "Rent",
  "Other",
] as const;

const RECEIPT_PROMPT = `
You are an expert at extracting information from receipts and bills.
Analyze the provided image and extract the following information:
- Merchant name (restaurant or store name)
- Date of purchase (YYYY-MM-DD format)
- Total amount
- Category of the expense (pick the single best match from the allowed list below based on the merchant and items)
- All items purchased with their individual amounts and types

Return the information in a JSON format with the following structure:
{
  "merchant_name": "RESTAURANT NAME",
  "date": "YYYY-MM-DD",
  "total_amount": 45.67,
  "category": "Food & Drinks",
  "items": [
    { "description": "Item name", "amount": 12.99, "type": "item" },
    { "description": "Tax", "amount": 1.99, "type": "tax" },
    { "description": "Discount", "amount": 2.50, "type": "discount" }
  ]
}

For the "category" field, use ONLY one of these exact values:
- "Food & Drinks": restaurants, cafes, bakeries, bars, food delivery, snacks, drinks, groceries/meals
- "Transportation": cabs, rideshares, fuel/gas, parking, tolls, transit, trains, buses, flights
- "Entertainment": movies, concerts, games, streaming, events, nightlife/activities
- "Shopping": clothing, electronics, retail stores, online shopping, household items, pharmacy/personal care
- "Utilities": electricity, water, gas, internet, mobile/phone bills, subscriptions
- "Rent": house/apartment rent, maintenance, lease/deposit payments
- "Other": anything that does not clearly fit the categories above

For the "type" field, use one of the following values:
- "item": For regular menu items or products
- "tax": For tax charges or all other additional fees like service fees
- "discount": For discounts or promotions (use positive amounts even for discounts)

If you cannot find some information, use null or empty values. Output ONLY valid JSON.
`;

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers":
    "authorization, x-client-info, apikey, content-type",
};

function json(body: unknown, status = 200): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...corsHeaders, "Content-Type": "application/json" },
  });
}

function cleanJson(raw: string): string {
  let s = raw.trim();
  if (s.startsWith("```json")) s = s.slice(7);
  else if (s.startsWith("```")) s = s.slice(3);
  if (s.endsWith("```")) s = s.slice(0, -3);
  return s.trim();
}

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: corsHeaders });
  if (req.method !== "POST") return json({ error: "Method not allowed" }, 405);

  const apiKey = Deno.env.get("GEMINI_API_KEY");
  if (!apiKey) return json({ error: "Receipt scanning is not configured" }, 500);

  let image: string | undefined;
  let mimeType = "image/jpeg";
  try {
    const body = await req.json();
    image = typeof body?.image === "string" ? body.image : undefined;
    if (typeof body?.mime_type === "string" && body.mime_type.startsWith("image/")) {
      mimeType = body.mime_type;
    }
  } catch {
    return json({ error: "Expected a JSON body" }, 400);
  }
  if (!image) return json({ error: "Missing image" }, 400);
  if ((image.length * 3) / 4 > MAX_IMAGE_BYTES) {
    return json({ error: "Image is too large" }, 413);
  }

  const geminiRes = await fetch(
    `https://generativelanguage.googleapis.com/v1beta/models/${GEMINI_MODEL}:generateContent`,
    {
      method: "POST",
      headers: { "Content-Type": "application/json", "x-goog-api-key": apiKey },
      body: JSON.stringify({
        contents: [{
          parts: [
            { text: RECEIPT_PROMPT },
            { inline_data: { mime_type: mimeType, data: image } },
          ],
        }],
        generationConfig: { responseMimeType: "application/json" },
      }),
    },
  );

  if (!geminiRes.ok) {
    console.error("Gemini error", geminiRes.status, await geminiRes.text());
    return json({ error: "Could not read the receipt right now" }, 502);
  }

  try {
    const data = await geminiRes.json();
    const text = data?.candidates?.[0]?.content?.parts?.[0]?.text;
    if (typeof text !== "string") throw new Error("empty response");
    const parsed = JSON.parse(cleanJson(text));
    if (parsed === null || typeof parsed !== "object" || Array.isArray(parsed)) {
      throw new Error("not an object");
    }
    const record = parsed as Record<string, unknown>;
    if (typeof record.category === "string") {
      const lower = record.category.trim().toLowerCase();
      const matched = ALLOWED_CATEGORIES.find((c) => c.toLowerCase() === lower);
      record.category = matched ?? null;
    }
    return json(record);
  } catch (e) {
    console.error("Unparseable Gemini output", e);
    return json({ error: "Could not read the receipt" }, 502);
  }
});
