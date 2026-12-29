-- Medusa v2.25.6 locale and currency catalogs, as captured by the existing reference migrations.
INSERT INTO public.locale (id, code, name)
SELECT 'locale_catalog_' || code, code, name
FROM jsonb_to_recordset($catalog$[
{"code":"en-US","name":"English (United States)"},
{"code":"en-GB","name":"English (United Kingdom)"},
{"code":"en-AU","name":"English (Australia)"},
{"code":"en-CA","name":"English (Canada)"},
{"code":"es-ES","name":"Spanish (Spain)"},
{"code":"es-MX","name":"Spanish (Mexico)"},
{"code":"es-AR","name":"Spanish (Argentina)"},
{"code":"fr-FR","name":"French (France)"},
{"code":"fr-CA","name":"French (Canada)"},
{"code":"fr-BE","name":"French (Belgium)"},
{"code":"de-DE","name":"German (Germany)"},
{"code":"de-AT","name":"German (Austria)"},
{"code":"de-CH","name":"German (Switzerland)"},
{"code":"it-IT","name":"Italian (Italy)"},
{"code":"pt-BR","name":"Portuguese (Brazil)"},
{"code":"pt-PT","name":"Portuguese (Portugal)"},
{"code":"nl-NL","name":"Dutch (Netherlands)"},
{"code":"nl-BE","name":"Dutch (Belgium)"},
{"code":"da-DK","name":"Danish (Denmark)"},
{"code":"sv-SE","name":"Swedish (Sweden)"},
{"code":"nb-NO","name":"Norwegian Bokmål (Norway)"},
{"code":"fi-FI","name":"Finnish (Finland)"},
{"code":"pl-PL","name":"Polish (Poland)"},
{"code":"lt-LT","name":"Lithuanian (Lithuania)"},
{"code":"cs-CZ","name":"Czech (Czech Republic)"},
{"code":"sk-SK","name":"Slovak (Slovakia)"},
{"code":"hu-HU","name":"Hungarian (Hungary)"},
{"code":"ro-RO","name":"Romanian (Romania)"},
{"code":"bg-BG","name":"Bulgarian (Bulgaria)"},
{"code":"el-GR","name":"Greek (Greece)"},
{"code":"tr-TR","name":"Turkish (Turkey)"},
{"code":"ru-RU","name":"Russian (Russia)"},
{"code":"uk-UA","name":"Ukrainian (Ukraine)"},
{"code":"ar-SA","name":"Arabic (Saudi Arabia)"},
{"code":"ar-AE","name":"Arabic (United Arab Emirates)"},
{"code":"ar-EG","name":"Arabic (Egypt)"},
{"code":"he-IL","name":"Hebrew (Israel)"},
{"code":"fa-IR","name":"Persian (Iran)"},
{"code":"hi-IN","name":"Hindi (India)"},
{"code":"bn-BD","name":"Bengali (Bangladesh)"},
{"code":"th-TH","name":"Thai (Thailand)"},
{"code":"vi-VN","name":"Vietnamese (Vietnam)"},
{"code":"id-ID","name":"Indonesian (Indonesia)"},
{"code":"ms-MY","name":"Malay (Malaysia)"},
{"code":"tl-PH","name":"Tagalog (Philippines)"},
{"code":"zh-CN","name":"Chinese Simplified (China)"},
{"code":"zh-TW","name":"Chinese Traditional (Taiwan)"},
{"code":"zh-HK","name":"Chinese Traditional (Hong Kong)"},
{"code":"ja-JP","name":"Japanese (Japan)"},
{"code":"ko-KR","name":"Korean (South Korea)"},
{"code":"ka-GE","name":"Georgian (Georgia)"},
{"code":"mn-MN","name":"Mongolian (Mongolia)"}
]$catalog$::jsonb) AS l(code text, name text)
ON CONFLICT (code) WHERE deleted_at IS NULL DO NOTHING;

-- Keep the demo Admin registration from the reference seed.
INSERT INTO public.locale (id, code, name)
SELECT 'locale_registered_demo_en_us', 'demo:en-US', name
FROM public.locale WHERE code = 'en-US' AND deleted_at IS NULL
ON CONFLICT (code) WHERE deleted_at IS NULL DO NOTHING;

INSERT INTO public.currency (code, name, symbol, symbol_native, decimal_digits, rounding, raw_rounding)
SELECT code, name, symbol, symbol_native, decimal_digits, rounding, shop.raw(rounding)
FROM jsonb_to_recordset($catalog$[
{"code":"usd","name":"US Dollar","symbol":"$","symbol_native":"$","decimal_digits":2,"rounding":0},
{"code":"cad","name":"Canadian Dollar","symbol":"CA$","symbol_native":"$","decimal_digits":2,"rounding":0},
{"code":"eur","name":"Euro","symbol":"€","symbol_native":"€","decimal_digits":2,"rounding":0},
{"code":"aed","name":"United Arab Emirates Dirham","symbol":"AED","symbol_native":"د.إ.‏","decimal_digits":2,"rounding":0},
{"code":"afn","name":"Afghan Afghani","symbol":"Af","symbol_native":"؋","decimal_digits":0,"rounding":0},
{"code":"all","name":"Albanian Lek","symbol":"ALL","symbol_native":"Lek","decimal_digits":0,"rounding":0},
{"code":"amd","name":"Armenian Dram","symbol":"AMD","symbol_native":"դր.","decimal_digits":0,"rounding":0},
{"code":"aoa","name":"Angolan Kwanza","symbol":"AOA","symbol_native":"Kz","decimal_digits":2,"rounding":0},
{"code":"ars","name":"Argentine Peso","symbol":"AR$","symbol_native":"$","decimal_digits":2,"rounding":0},
{"code":"aud","name":"Australian Dollar","symbol":"AU$","symbol_native":"$","decimal_digits":2,"rounding":0},
{"code":"awg","name":"Aruban Florin","symbol":"Afl.","symbol_native":"Afl.","decimal_digits":2,"rounding":0},
{"code":"azn","name":"Azerbaijani Manat","symbol":"man.","symbol_native":"ман.","decimal_digits":2,"rounding":0},
{"code":"bam","name":"Bosnia-Herzegovina Convertible Mark","symbol":"KM","symbol_native":"KM","decimal_digits":2,"rounding":0},
{"code":"bdt","name":"Bangladeshi Taka","symbol":"Tk","symbol_native":"৳","decimal_digits":2,"rounding":0},
{"code":"bgn","name":"Bulgarian Lev","symbol":"BGN","symbol_native":"лв.","decimal_digits":2,"rounding":0},
{"code":"bhd","name":"Bahraini Dinar","symbol":"BD","symbol_native":"د.ب.‏","decimal_digits":3,"rounding":0},
{"code":"bif","name":"Burundian Franc","symbol":"FBu","symbol_native":"FBu","decimal_digits":0,"rounding":0},
{"code":"bnd","name":"Brunei Dollar","symbol":"BN$","symbol_native":"$","decimal_digits":2,"rounding":0},
{"code":"bob","name":"Bolivian Boliviano","symbol":"Bs","symbol_native":"Bs","decimal_digits":2,"rounding":0},
{"code":"brl","name":"Brazilian Real","symbol":"R$","symbol_native":"R$","decimal_digits":2,"rounding":0},
{"code":"bwp","name":"Botswanan Pula","symbol":"BWP","symbol_native":"P","decimal_digits":2,"rounding":0},
{"code":"byn","name":"Belarusian Ruble","symbol":"Br","symbol_native":"руб.","decimal_digits":2,"rounding":0},
{"code":"bzd","name":"Belize Dollar","symbol":"BZ$","symbol_native":"$","decimal_digits":2,"rounding":0},
{"code":"cdf","name":"Congolese Franc","symbol":"CDF","symbol_native":"FrCD","decimal_digits":2,"rounding":0},
{"code":"chf","name":"Swiss Franc","symbol":"CHF","symbol_native":"CHF","decimal_digits":2,"rounding":0.05},
{"code":"clp","name":"Chilean Peso","symbol":"CL$","symbol_native":"$","decimal_digits":0,"rounding":0},
{"code":"cny","name":"Chinese Yuan","symbol":"CN¥","symbol_native":"CN¥","decimal_digits":2,"rounding":0},
{"code":"cop","name":"Colombian Peso","symbol":"CO$","symbol_native":"$","decimal_digits":0,"rounding":0},
{"code":"crc","name":"Costa Rican Colón","symbol":"₡","symbol_native":"₡","decimal_digits":0,"rounding":0},
{"code":"cve","name":"Cape Verdean Escudo","symbol":"CV$","symbol_native":"CV$","decimal_digits":2,"rounding":0},
{"code":"czk","name":"Czech Republic Koruna","symbol":"Kč","symbol_native":"Kč","decimal_digits":2,"rounding":0},
{"code":"djf","name":"Djiboutian Franc","symbol":"Fdj","symbol_native":"Fdj","decimal_digits":0,"rounding":0},
{"code":"dkk","name":"Danish Krone","symbol":"Dkr","symbol_native":"kr","decimal_digits":2,"rounding":0},
{"code":"dop","name":"Dominican Peso","symbol":"RD$","symbol_native":"RD$","decimal_digits":2,"rounding":0},
{"code":"dzd","name":"Algerian Dinar","symbol":"DA","symbol_native":"د.ج.‏","decimal_digits":2,"rounding":0},
{"code":"eek","name":"Estonian Kroon","symbol":"Ekr","symbol_native":"kr","decimal_digits":2,"rounding":0},
{"code":"egp","name":"Egyptian Pound","symbol":"EGP","symbol_native":"ج.م.‏","decimal_digits":2,"rounding":0},
{"code":"ern","name":"Eritrean Nakfa","symbol":"Nfk","symbol_native":"Nfk","decimal_digits":2,"rounding":0},
{"code":"etb","name":"Ethiopian Birr","symbol":"Br","symbol_native":"Br","decimal_digits":2,"rounding":0},
{"code":"gbp","name":"British Pound Sterling","symbol":"£","symbol_native":"£","decimal_digits":2,"rounding":0},
{"code":"gel","name":"Georgian Lari","symbol":"GEL","symbol_native":"GEL","decimal_digits":2,"rounding":0},
{"code":"ghs","name":"Ghanaian Cedi","symbol":"GH₵","symbol_native":"GH₵","decimal_digits":2,"rounding":0},
{"code":"gmd","name":"Gambian Dalasi","symbol":"D","symbol_native":"D","decimal_digits":2,"rounding":0},
{"code":"gnf","name":"Guinean Franc","symbol":"FG","symbol_native":"FG","decimal_digits":0,"rounding":0},
{"code":"gtq","name":"Guatemalan Quetzal","symbol":"GTQ","symbol_native":"Q","decimal_digits":2,"rounding":0},
{"code":"hkd","name":"Hong Kong Dollar","symbol":"HK$","symbol_native":"$","decimal_digits":2,"rounding":0},
{"code":"hnl","name":"Honduran Lempira","symbol":"HNL","symbol_native":"L","decimal_digits":2,"rounding":0},
{"code":"hrk","name":"Croatian Kuna","symbol":"kn","symbol_native":"kn","decimal_digits":2,"rounding":0},
{"code":"htg","name":"Haitian Gourde","symbol":"HTG","symbol_native":"G","decimal_digits":2,"rounding":0},
{"code":"huf","name":"Hungarian Forint","symbol":"Ft","symbol_native":"Ft","decimal_digits":0,"rounding":0},
{"code":"idr","name":"Indonesian Rupiah","symbol":"Rp","symbol_native":"Rp","decimal_digits":0,"rounding":0},
{"code":"ils","name":"Israeli New Sheqel","symbol":"₪","symbol_native":"₪","decimal_digits":2,"rounding":0},
{"code":"inr","name":"Indian Rupee","symbol":"Rs","symbol_native":"₹","decimal_digits":2,"rounding":0},
{"code":"iqd","name":"Iraqi Dinar","symbol":"IQD","symbol_native":"د.ع.‏","decimal_digits":0,"rounding":0},
{"code":"irr","name":"Iranian Rial","symbol":"IRR","symbol_native":"﷼","decimal_digits":0,"rounding":0},
{"code":"irt","name":"Iranian Toman","symbol":"IRT","symbol_native":"تومان","decimal_digits":0,"rounding":0},
{"code":"isk","name":"Icelandic Króna","symbol":"Ikr","symbol_native":"kr","decimal_digits":0,"rounding":0},
{"code":"jmd","name":"Jamaican Dollar","symbol":"J$","symbol_native":"$","decimal_digits":2,"rounding":0},
{"code":"jod","name":"Jordanian Dinar","symbol":"JD","symbol_native":"د.أ.‏","decimal_digits":3,"rounding":0},
{"code":"jpy","name":"Japanese Yen","symbol":"¥","symbol_native":"￥","decimal_digits":0,"rounding":0},
{"code":"kes","name":"Kenyan Shilling","symbol":"Ksh","symbol_native":"Ksh","decimal_digits":2,"rounding":0},
{"code":"khr","name":"Cambodian Riel","symbol":"KHR","symbol_native":"៛","decimal_digits":2,"rounding":0},
{"code":"kmf","name":"Comorian Franc","symbol":"CF","symbol_native":"FC","decimal_digits":0,"rounding":0},
{"code":"krw","name":"South Korean Won","symbol":"₩","symbol_native":"₩","decimal_digits":0,"rounding":0},
{"code":"kwd","name":"Kuwaiti Dinar","symbol":"KD","symbol_native":"د.ك.‏","decimal_digits":3,"rounding":0},
{"code":"kzt","name":"Kazakhstani Tenge","symbol":"KZT","symbol_native":"тңг.","decimal_digits":2,"rounding":0},
{"code":"lbp","name":"Lebanese Pound","symbol":"LB£","symbol_native":"ل.ل.‏","decimal_digits":0,"rounding":0},
{"code":"lkr","name":"Sri Lankan Rupee","symbol":"SLRs","symbol_native":"SL Re","decimal_digits":2,"rounding":0},
{"code":"ltl","name":"Lithuanian Litas","symbol":"Lt","symbol_native":"Lt","decimal_digits":2,"rounding":0},
{"code":"lvl","name":"Latvian Lats","symbol":"Ls","symbol_native":"Ls","decimal_digits":2,"rounding":0},
{"code":"lyd","name":"Libyan Dinar","symbol":"LD","symbol_native":"د.ل.‏","decimal_digits":3,"rounding":0},
{"code":"mad","name":"Moroccan Dirham","symbol":"MAD","symbol_native":"د.م.‏","decimal_digits":2,"rounding":0},
{"code":"mdl","name":"Moldovan Leu","symbol":"MDL","symbol_native":"MDL","decimal_digits":2,"rounding":0},
{"code":"mga","name":"Malagasy Ariary","symbol":"MGA","symbol_native":"MGA","decimal_digits":0,"rounding":0},
{"code":"mkd","name":"Macedonian Denar","symbol":"MKD","symbol_native":"MKD","decimal_digits":2,"rounding":0},
{"code":"mmk","name":"Myanma Kyat","symbol":"MMK","symbol_native":"K","decimal_digits":0,"rounding":0},
{"code":"mnt","name":"Mongolian Tugrig","symbol":"MNT","symbol_native":"₮","decimal_digits":0,"rounding":0},
{"code":"mop","name":"Macanese Pataca","symbol":"MOP$","symbol_native":"MOP$","decimal_digits":2,"rounding":0},
{"code":"mur","name":"Mauritian Rupee","symbol":"MURs","symbol_native":"MURs","decimal_digits":0,"rounding":0},
{"code":"mwk","name":"Malawian Kwacha","symbol":"K","symbol_native":"K","decimal_digits":2,"rounding":0},
{"code":"mxn","name":"Mexican Peso","symbol":"MX$","symbol_native":"$","decimal_digits":2,"rounding":0},
{"code":"myr","name":"Malaysian Ringgit","symbol":"RM","symbol_native":"RM","decimal_digits":2,"rounding":0},
{"code":"mzn","name":"Mozambican Metical","symbol":"MTn","symbol_native":"MTn","decimal_digits":2,"rounding":0},
{"code":"nad","name":"Namibian Dollar","symbol":"N$","symbol_native":"N$","decimal_digits":2,"rounding":0},
{"code":"ngn","name":"Nigerian Naira","symbol":"₦","symbol_native":"₦","decimal_digits":2,"rounding":0},
{"code":"nio","name":"Nicaraguan Córdoba","symbol":"C$","symbol_native":"C$","decimal_digits":2,"rounding":0},
{"code":"nok","name":"Norwegian Krone","symbol":"Nkr","symbol_native":"kr","decimal_digits":2,"rounding":0},
{"code":"npr","name":"Nepalese Rupee","symbol":"NPRs","symbol_native":"नेरू","decimal_digits":2,"rounding":0},
{"code":"nzd","name":"New Zealand Dollar","symbol":"NZ$","symbol_native":"$","decimal_digits":2,"rounding":0},
{"code":"omr","name":"Omani Rial","symbol":"OMR","symbol_native":"ر.ع.‏","decimal_digits":3,"rounding":0},
{"code":"pab","name":"Panamanian Balboa","symbol":"B/.","symbol_native":"B/.","decimal_digits":2,"rounding":0},
{"code":"pen","name":"Peruvian Nuevo Sol","symbol":"S/.","symbol_native":"S/.","decimal_digits":2,"rounding":0},
{"code":"php","name":"Philippine Peso","symbol":"₱","symbol_native":"₱","decimal_digits":2,"rounding":0},
{"code":"pkr","name":"Pakistani Rupee","symbol":"PKRs","symbol_native":"₨","decimal_digits":0,"rounding":0},
{"code":"pln","name":"Polish Zloty","symbol":"zł","symbol_native":"zł","decimal_digits":2,"rounding":0},
{"code":"pyg","name":"Paraguayan Guarani","symbol":"₲","symbol_native":"₲","decimal_digits":0,"rounding":0},
{"code":"qar","name":"Qatari Rial","symbol":"QR","symbol_native":"ر.ق.‏","decimal_digits":2,"rounding":0},
{"code":"ron","name":"Romanian Leu","symbol":"RON","symbol_native":"RON","decimal_digits":2,"rounding":0},
{"code":"rsd","name":"Serbian Dinar","symbol":"din.","symbol_native":"дин.","decimal_digits":0,"rounding":0},
{"code":"rub","name":"Russian Ruble","symbol":"RUB","symbol_native":"₽.","decimal_digits":2,"rounding":0},
{"code":"rwf","name":"Rwandan Franc","symbol":"RWF","symbol_native":"FR","decimal_digits":0,"rounding":0},
{"code":"sar","name":"Saudi Riyal","symbol":"SR","symbol_native":"ر.س.‏","decimal_digits":2,"rounding":0},
{"code":"sdg","name":"Sudanese Pound","symbol":"SDG","symbol_native":"SDG","decimal_digits":2,"rounding":0},
{"code":"sek","name":"Swedish Krona","symbol":"Skr","symbol_native":"kr","decimal_digits":2,"rounding":0},
{"code":"sgd","name":"Singapore Dollar","symbol":"S$","symbol_native":"$","decimal_digits":2,"rounding":0},
{"code":"sos","name":"Somali Shilling","symbol":"Ssh","symbol_native":"Ssh","decimal_digits":0,"rounding":0},
{"code":"syp","name":"Syrian Pound","symbol":"SY£","symbol_native":"ل.س.‏","decimal_digits":0,"rounding":0},
{"code":"thb","name":"Thai Baht","symbol":"฿","symbol_native":"฿","decimal_digits":2,"rounding":0},
{"code":"tnd","name":"Tunisian Dinar","symbol":"DT","symbol_native":"د.ت.‏","decimal_digits":3,"rounding":0},
{"code":"top","name":"Tongan Paʻanga","symbol":"T$","symbol_native":"T$","decimal_digits":2,"rounding":0},
{"code":"tjs","name":"Tajikistani Somoni","symbol":"TJS","symbol_native":"с.","decimal_digits":2,"rounding":0},
{"code":"try","name":"Turkish Lira","symbol":"₺","symbol_native":"₺","decimal_digits":2,"rounding":0},
{"code":"ttd","name":"Trinidad and Tobago Dollar","symbol":"TT$","symbol_native":"$","decimal_digits":2,"rounding":0},
{"code":"twd","name":"New Taiwan Dollar","symbol":"NT$","symbol_native":"NT$","decimal_digits":2,"rounding":0},
{"code":"tzs","name":"Tanzanian Shilling","symbol":"TSh","symbol_native":"TSh","decimal_digits":0,"rounding":0},
{"code":"uah","name":"Ukrainian Hryvnia","symbol":"₴","symbol_native":"₴","decimal_digits":2,"rounding":0},
{"code":"ugx","name":"Ugandan Shilling","symbol":"USh","symbol_native":"USh","decimal_digits":0,"rounding":0},
{"code":"uyu","name":"Uruguayan Peso","symbol":"$U","symbol_native":"$","decimal_digits":2,"rounding":0},
{"code":"uzs","name":"Uzbekistan Som","symbol":"UZS","symbol_native":"UZS","decimal_digits":0,"rounding":0},
{"code":"vef","name":"Venezuelan Bolívar","symbol":"Bs.F.","symbol_native":"Bs.F.","decimal_digits":2,"rounding":0},
{"code":"vnd","name":"Vietnamese Dong","symbol":"₫","symbol_native":"₫","decimal_digits":0,"rounding":0},
{"code":"xaf","name":"CFA Franc BEAC","symbol":"FCFA","symbol_native":"FCFA","decimal_digits":0,"rounding":0},
{"code":"xof","name":"CFA Franc BCEAO","symbol":"CFA","symbol_native":"CFA","decimal_digits":0,"rounding":0},
{"code":"xpf","name":"CFP Franc","symbol":"₣","symbol_native":"₣","decimal_digits":0,"rounding":0},
{"code":"yer","name":"Yemeni Rial","symbol":"YR","symbol_native":"ر.ي.‏","decimal_digits":0,"rounding":0},
{"code":"zar","name":"South African Rand","symbol":"R","symbol_native":"R","decimal_digits":2,"rounding":0},
{"code":"zmk","name":"Zambian Kwacha","symbol":"ZK","symbol_native":"ZK","decimal_digits":0,"rounding":0},
{"code":"zwl","name":"Zimbabwean Dollar","symbol":"ZWL$","symbol_native":"ZWL$","decimal_digits":0,"rounding":0}
]$catalog$::jsonb)
AS c(code text, name text, symbol text, symbol_native text, decimal_digits integer, rounding numeric)
ON CONFLICT (code) DO NOTHING;

GRANT INSERT (id, code, name) ON public.locale TO shop;
GRANT SELECT ON public.translation, public.translation_settings, public.promotion_campaign TO shop;
GRANT INSERT (id, entity_type, fields, is_active), UPDATE (fields, is_active, updated_at, deleted_at)
    ON public.translation_settings TO shop;

CREATE FUNCTION shop.pricing_locales_valid(code text) RETURNS boolean
LANGUAGE sql IMMUTABLE STRICT SET search_path = pg_catalog AS $$
    SELECT code COLLATE "C" ~ '^[a-z]{2,3}(-[A-Z][a-z]{3})?(-([A-Z]{2}|[0-9]{3}))?$'
        AND octet_length(code) <= 12;
$$;

-- The locale table has a platform-wide code key. Keep tenant names in scoped registration
-- rows and keep the canonical code available to Medusa's store_locale relationships.
CREATE FUNCTION shop.pricing_locales_registered(t text, sought text) RETURNS boolean
LANGUAGE sql STABLE SET search_path = pg_catalog AS $$
    SELECT EXISTS (
        SELECT FROM public.locale l
        WHERE l.code = t || ':' || sought AND l.deleted_at IS NULL
    ) OR EXISTS (
        SELECT FROM public.store s
        JOIN public.store_locale sl ON sl.store_id = s.id AND sl.deleted_at IS NULL
        WHERE s.deleted_at IS NULL AND sl.locale_code = sought
            AND (s.metadata->>'tenant' = t
                OR (s.metadata->>'tenant' IS NULL AND s.id = 'store_' || t))
    );
$$;

CREATE FUNCTION shop.api_locales_create(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql SET search_path = pg_catalog AS $$
DECLARE
    locale_code text := body->>'locale';
    display_name text := body->>'name';
BEGIN
    IF jsonb_typeof(body) IS DISTINCT FROM 'object'
        OR body - ARRAY['locale', 'name'] <> '{}' OR jsonb_typeof(body->'locale') IS DISTINCT FROM 'string'
        OR NOT shop.pricing_locales_valid(locale_code)
        OR (body ? 'name' AND (jsonb_typeof(body->'name') IS DISTINCT FROM 'string'
            OR display_name !~ '[^[:space:]]' OR octet_length(display_name) > 128))
    THEN PERFORM shop.reject(400); END IF;

    PERFORM pg_advisory_xact_lock(hashtextextended('pricing:locale:' || t || ':' || locale_code, 0));
    IF shop.pricing_locales_registered(t, locale_code) THEN PERFORM shop.reject(409); END IF;

    INSERT INTO public.locale (id, code, name)
    VALUES (shop.uid('locale_custom_'), locale_code, locale_code)
    ON CONFLICT (code) WHERE deleted_at IS NULL DO NOTHING;

    INSERT INTO public.locale (id, code, name)
    SELECT shop.uid('locale_registered_'), t || ':' || locale_code, coalesce(display_name, l.name)
    FROM public.locale l WHERE l.code = locale_code AND l.deleted_at IS NULL
    ON CONFLICT (code) WHERE deleted_at IS NULL DO NOTHING;
    IF NOT FOUND THEN PERFORM shop.reject(409); END IF;
    RETURN jsonb_build_object('locale', locale_code);
END;
$$;

CREATE FUNCTION shop.pricing_locales_projection(selection text, defaults text[], allowed text[]) RETURNS text[]
LANGUAGE plpgsql IMMUTABLE SET search_path = pg_catalog AS $$
DECLARE
    additive boolean := left(selection, 1) IN ('+', ' ');
    fields text[];
BEGIN
    IF selection IS NULL THEN RETURN defaults; END IF;
    fields := string_to_array(CASE WHEN additive THEN substr(selection, 2) ELSE selection END, ',');
    IF cardinality(fields) = 0 OR NOT fields <@ allowed OR
        cardinality(fields) <> (SELECT count(DISTINCT field) FROM unnest(fields) AS f(field))
    THEN PERFORM shop.reject(400); END IF;
    RETURN CASE WHEN additive THEN fields || defaults ELSE fields END;
END;
$$;

CREATE FUNCTION shop.pricing_locales_project(doc jsonb, fields text[]) RETURNS jsonb
LANGUAGE sql IMMUTABLE SET search_path = pg_catalog AS $$
    SELECT coalesce(jsonb_object_agg(key, value), '{}'::jsonb)
    FROM jsonb_each(doc) WHERE key = ANY(fields);
$$;

CREATE FUNCTION shop.pricing_locales_page(value text, fallback integer, lower_bound integer, upper_bound integer)
RETURNS integer LANGUAGE plpgsql IMMUTABLE SET search_path = pg_catalog AS $$
BEGIN
    IF value IS NULL THEN RETURN fallback; END IF;
    IF value COLLATE "C" !~ '^[0-9]{1,7}$' THEN PERFORM shop.reject(400); END IF;
    IF value::integer NOT BETWEEN lower_bound AND upper_bound THEN PERFORM shop.reject(400); END IF;
    RETURN value::integer;
END;
$$;

CREATE FUNCTION shop.pricing_locales_values(value jsonb, maximum integer) RETURNS text[]
LANGUAGE plpgsql IMMUTABLE SET search_path = pg_catalog AS $$
DECLARE
    values_seen text[];
BEGIN
    IF value IS NULL THEN RETURN ARRAY[]::text[]; END IF;
    IF jsonb_typeof(value) = 'string' THEN value := jsonb_build_array(value); END IF;
    IF jsonb_typeof(value) <> 'array' THEN PERFORM shop.reject(400); END IF;
    IF jsonb_array_length(value) NOT BETWEEN 1 AND maximum OR EXISTS (
        SELECT FROM jsonb_array_elements(value) AS e(item)
        WHERE jsonb_typeof(item) <> 'string' OR item #>> '{}' = ''
    ) THEN PERFORM shop.reject(400); END IF;
    SELECT array_agg(item ORDER BY pos) INTO values_seen
    FROM jsonb_array_elements_text(value) WITH ORDINALITY AS e(item, pos);
    IF cardinality(values_seen) <> (SELECT count(DISTINCT x) FROM unnest(values_seen) AS u(x))
    THEN PERFORM shop.reject(400); END IF;
    RETURN values_seen;
END;
$$;

CREATE FUNCTION shop.pricing_locales_catalog(t text, sought text, body jsonb, currency boolean, single boolean)
RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path = pg_catalog AS $$
DECLARE
    code_cap integer := CASE WHEN currency THEN 200 ELSE 64 END;
    defaults text[] := CASE WHEN currency THEN ARRAY['code','name','symbol','symbol_native','decimal_digits','rounding']
        ELSE ARRAY['code','name'] END;
    allowed text[] := CASE WHEN currency THEN defaults || ARRAY['raw_rounding'] ELSE defaults END;
    selectors text[] := ARRAY[]::text[];
    fields text[];
    member record;
    sort_field text := coalesce(body->>'order', 'code');
    sort_desc boolean := left(sort_field, 1) = '-';
    needle text := lower(coalesce(body->>'q', ''));
    page_limit integer;
    page_offset integer;
    data jsonb;
    key_name text := CASE WHEN currency THEN 'currency' ELSE 'locale' END;
BEGIN
    IF jsonb_typeof(body) IS DISTINCT FROM 'object'
        OR octet_length(body::text) > (CASE WHEN currency THEN 9000 ELSE 1400 END)
    THEN PERFORM shop.reject(400); END IF;

    FOR member IN SELECT key, value FROM jsonb_each(body) LOOP
        IF NOT single AND (member.key = 'code' OR member.key COLLATE "C" ~ '^code\[([0-9]{1,3})?\]$') THEN
            IF member.key COLLATE "C" ~ '[0-9]' AND substring(member.key from '[0-9]+')::integer >= code_cap
            THEN PERFORM shop.reject(400); END IF;
            selectors := selectors || shop.pricing_locales_values(member.value, code_cap);
        ELSIF (member.key = 'fields' OR (NOT single AND member.key IN ('q','order','limit','offset')))
            AND jsonb_typeof(member.value) = 'string' AND member.value #>> '{}' <> '' THEN
            CONTINUE;
        ELSE PERFORM shop.reject(400);
        END IF;
    END LOOP;

    IF cardinality(selectors) > code_cap OR cardinality(selectors) <>
            (SELECT count(DISTINCT x) FROM unnest(selectors) AS u(x))
        OR EXISTS (
            SELECT FROM unnest(selectors) AS u(x)
            WHERE CASE WHEN currency THEN x COLLATE "C" !~ '^[A-Za-z]{3}$'
                ELSE NOT shop.pricing_locales_valid(x) END
        ) OR (NOT currency AND octet_length(needle) > 64)
    THEN PERFORM shop.reject(400); END IF;
    IF currency THEN
        selectors := ARRAY(SELECT lower(x COLLATE "C") FROM unnest(selectors) AS u(x));
    END IF;
    fields := shop.pricing_locales_projection(body->>'fields', defaults, allowed);

    IF single THEN
        IF currency AND sought COLLATE "C" ~ '^[A-Za-z]{3}$' THEN
            SELECT to_jsonb(c) INTO data FROM public.currency c
            WHERE c.code = lower(sought COLLATE "C") AND c.deleted_at IS NULL;
        ELSIF NOT currency AND shop.pricing_locales_valid(sought) AND shop.pricing_locales_registered(t, sought) THEN
            SELECT jsonb_build_object('code', sought, 'name', l.name) INTO data
            FROM public.locale l WHERE l.code IN (t || ':' || sought, sought) AND l.deleted_at IS NULL
            ORDER BY (l.code = t || ':' || sought) DESC LIMIT 1;
        END IF;
        IF data IS NULL THEN PERFORM shop.reject(404); END IF;
        RETURN jsonb_build_object(key_name, shop.pricing_locales_project(data, fields));
    END IF;

    IF sort_desc THEN sort_field := substr(sort_field, 2); END IF;
    IF NOT sort_field = ANY(defaults) THEN PERFORM shop.reject(400); END IF;
    page_limit := shop.pricing_locales_page(body->>'limit', 200, 0, 1000);
    page_offset := shop.pricing_locales_page(body->>'offset', 0, 0, 1000000);
    RETURN (
        WITH local_names AS (
            SELECT substr(l.code, length(t) + 2) AS code, l.name
            FROM public.locale l WHERE starts_with(l.code, t || ':') AND l.deleted_at IS NULL
        ), catalog AS (
            SELECT c.code, c.name, to_jsonb(c) AS document
            FROM public.currency c WHERE currency AND c.deleted_at IS NULL
            UNION ALL
            SELECT l.code, coalesce(r.name, l.name),
                jsonb_build_object('code', l.code, 'name', coalesce(r.name, l.name))
            FROM public.locale l LEFT JOIN local_names r ON r.code = l.code
            WHERE NOT currency AND l.deleted_at IS NULL AND strpos(l.code, ':') = 0
                AND (NOT starts_with(l.id, 'locale_custom_') OR r.code IS NOT NULL
                    OR shop.pricing_locales_registered(t, l.code))
        ), matched AS (
            SELECT code, document, row_number() OVER (
                ORDER BY
                    CASE WHEN NOT sort_desc AND sort_field IN ('decimal_digits','rounding')
                        THEN (document->>sort_field)::numeric END,
                    CASE WHEN sort_desc AND sort_field IN ('decimal_digits','rounding')
                        THEN (document->>sort_field)::numeric END DESC,
                    CASE WHEN NOT sort_desc AND sort_field NOT IN ('decimal_digits','rounding')
                        THEN document->>sort_field END,
                    CASE WHEN sort_desc AND sort_field NOT IN ('decimal_digits','rounding')
                        THEN document->>sort_field END DESC,
                    code
            ) AS position
            FROM catalog
            WHERE (cardinality(selectors) = 0 OR code = ANY(selectors))
                AND (needle = '' OR strpos(lower(name), needle) > 0 OR strpos(lower(code), needle) > 0)
        )
        SELECT jsonb_build_object((CASE WHEN currency THEN 'currencies' ELSE 'locales' END),
            coalesce(jsonb_agg(shop.pricing_locales_project(document, fields) ORDER BY position)
                FILTER (WHERE position > page_offset AND position <= page_offset + page_limit), '[]'::jsonb),
            'count', count(*), 'offset', page_offset, 'limit', page_limit)
        FROM matched
    );
END;
$$;

CREATE FUNCTION shop.api_get_locales(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE sql STABLE SET search_path = pg_catalog AS $$
    SELECT shop.pricing_locales_catalog(t, rid, body, false, false);
$$;

CREATE FUNCTION shop.api_get_locales_id(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE sql STABLE SET search_path = pg_catalog AS $$
    SELECT shop.pricing_locales_catalog(t, rid, body, false, true);
$$;

CREATE FUNCTION shop.api_get_currencies(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE sql STABLE SET search_path = pg_catalog AS $$
    SELECT shop.pricing_locales_catalog(t, rid, body, true, false);
$$;

CREATE FUNCTION shop.api_get_currencies_id(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE sql STABLE SET search_path = pg_catalog AS $$
    SELECT shop.pricing_locales_catalog(t, rid, body, true, true);
$$;

CREATE FUNCTION shop.pricing_locales_registry(kind text) RETURNS text[]
LANGUAGE sql IMMUTABLE STRICT SET search_path = pg_catalog AS $$
    SELECT CASE kind
        WHEN 'product' THEN ARRAY['title']
        WHEN 'product_variant' THEN ARRAY['title','material']
        WHEN 'product_collection' THEN ARRAY['title']
        WHEN 'product_category' THEN ARRAY['name','description']
        WHEN 'collection' THEN ARRAY['name']
        WHEN 'category' THEN ARRAY['name','description']
        WHEN 'campaign' THEN ARRAY['title']
        WHEN 'region' THEN ARRAY['name']
    END;
$$;

CREATE FUNCTION shop.pricing_locales_setting_document(
    s public.translation_settings, kind text, listing boolean
) RETURNS jsonb LANGUAGE sql STABLE SET search_path = pg_catalog AS $$
    -- Keep the active and retired field lists together in the native JSON settings column.
    -- An existing native array is read as an active list.
    WITH fields AS (
        SELECT CASE WHEN jsonb_typeof(s.fields) = 'array' THEN s.fields ELSE s.fields->'active' END AS active,
            coalesce(s.fields->'inactive','[]'::jsonb) AS retired
    ), visible AS (
        SELECT CASE WHEN listing AND NOT s.is_active THEN '[]'::jsonb ELSE active END AS active,
            retired FROM fields
    )
    SELECT jsonb_build_object('id', kind, 'fields', active, 'is_active', s.is_active,
        'inactive_fields', CASE WHEN listing THEN coalesce((
            SELECT jsonb_agg(name ORDER BY pos)
            FROM unnest(shop.pricing_locales_registry(kind)) WITH ORDINALITY AS f(name,pos)
            WHERE NOT active ? name), '[]'::jsonb) ELSE retired END)
        || CASE WHEN listing THEN '{}'::jsonb ELSE jsonb_build_object(
            'entity_type', kind, 'created_at', s.created_at, 'updated_at', s.updated_at) END
    FROM visible;
$$;

CREATE FUNCTION shop.api_localecfg_settings(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path = pg_catalog AS $$
DECLARE
    sought text := body->>'entity_type';
    active text := body->>'is_active';
BEGIN
    IF jsonb_typeof(body) IS DISTINCT FROM 'object'
        OR body - ARRAY['entity_type','is_active'] <> '{}'
        OR (body ? 'entity_type' AND (jsonb_typeof(body->'entity_type') <> 'string'
            OR shop.pricing_locales_registry(sought) IS NULL))
        OR (body ? 'is_active' AND (jsonb_typeof(body->'is_active') <> 'string' OR active NOT IN ('true','false')))
    THEN PERFORM shop.reject(400); END IF;

    RETURN (SELECT jsonb_build_object('translation_settings', coalesce(jsonb_object_agg(kind,
        shop.pricing_locales_setting_document(s, kind, true)), '{}'::jsonb))
        FROM public.translation_settings s
        CROSS JOIN LATERAL (SELECT substr(s.entity_type, length(t) + 2) AS kind) k
        WHERE starts_with(s.entity_type, t || ':') AND s.deleted_at IS NULL
            AND shop.pricing_locales_registry(kind) IS NOT NULL
            AND (sought IS NULL OR sought = kind)
            AND (active IS NULL OR s.is_active = active::boolean));
END;
$$;

CREATE FUNCTION shop.api_localecfg_settings_batch(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql SET search_path = pg_catalog AS $$
DECLARE
    lane text;
    entry jsonb;
    kind text;
    fields text[];
    chosen jsonb;
    retired jsonb;
    known text[] := ARRAY[]::text[];
    made jsonb := '[]';
    moved jsonb := '[]';
    gone jsonb := '[]';
    row_data public.translation_settings;
BEGIN
    IF jsonb_typeof(body) IS DISTINCT FROM 'object' OR body = '{}'
        OR body - ARRAY['create','update','delete'] <> '{}'
    THEN PERFORM shop.reject(400); END IF;

    FOREACH lane IN ARRAY ARRAY['create','update','delete'] LOOP
        IF NOT body ? lane THEN CONTINUE; END IF;
        IF jsonb_typeof(body->lane) <> 'array' THEN PERFORM shop.reject(400); END IF;
        IF jsonb_array_length(body->lane) > 8 THEN PERFORM shop.reject(400); END IF;
        FOR entry IN SELECT value FROM jsonb_array_elements(body->lane) LOOP
            IF lane = 'delete' THEN
                IF jsonb_typeof(entry) <> 'string' THEN PERFORM shop.reject(400); END IF;
                kind := entry #>> '{}';
            ELSE
                IF jsonb_typeof(entry) <> 'object'
                    OR entry - ARRAY['id','entity_type','fields','is_active'] <> '{}'
                    OR (entry ? 'is_active' AND jsonb_typeof(entry->'is_active') <> 'boolean')
                THEN PERFORM shop.reject(400); END IF;
                IF lane = 'create' THEN
                    IF entry ? 'id' OR NOT entry ? 'fields'
                        OR jsonb_typeof(entry->'entity_type') IS DISTINCT FROM 'string'
                    THEN PERFORM shop.reject(400); END IF;
                    kind := entry->>'entity_type';
                ELSE
                    kind := entry->>'id';
                    IF jsonb_typeof(entry->'id') IS DISTINCT FROM 'string'
                        OR entry = jsonb_build_object('id', kind)
                        OR (entry ? 'entity_type' AND (jsonb_typeof(entry->'entity_type') <> 'string'
                            OR entry->>'entity_type' <> kind))
                    THEN PERFORM shop.reject(400); END IF;
                END IF;
                IF entry ? 'fields' THEN
                    IF jsonb_typeof(entry->'fields') <> 'array' THEN PERFORM shop.reject(400); END IF;
                    fields := shop.pricing_locales_values(entry->'fields', 8);
                    IF NOT fields <@ shop.pricing_locales_registry(kind) THEN PERFORM shop.reject(400); END IF;
                END IF;
            END IF;
            IF shop.pricing_locales_registry(kind) IS NULL OR kind = ANY(known)
            THEN PERFORM shop.reject(400); END IF;
            known := array_append(known, kind);
        END LOOP;
    END LOOP;

    PERFORM pg_advisory_xact_lock(hashtextextended('pricing:translation-settings:' || t, 0));

    FOR entry IN SELECT value FROM jsonb_array_elements(body->'create') LOOP
        kind := entry->>'entity_type';
        INSERT INTO public.translation_settings (id, entity_type, fields, is_active)
        VALUES (shop.uid('trset_'), t || ':' || kind,
            jsonb_build_object('active', entry->'fields', 'inactive', '[]'::jsonb),
            coalesce((entry->>'is_active')::boolean, true))
        ON CONFLICT (entity_type) WHERE deleted_at IS NULL DO NOTHING
        RETURNING * INTO row_data;
        IF NOT FOUND THEN PERFORM shop.reject(409); END IF;
        made := made || jsonb_build_array(shop.pricing_locales_setting_document(row_data, kind, false));
    END LOOP;

    FOR entry IN SELECT value FROM jsonb_array_elements(body->'update') LOOP
        kind := entry->>'id';
        SELECT * INTO row_data FROM public.translation_settings s
        WHERE s.entity_type = t || ':' || kind AND s.deleted_at IS NULL FOR UPDATE;
        IF NOT FOUND THEN PERFORM shop.reject(404); END IF;
        IF entry ? 'fields' THEN
            chosen := entry->'fields';
            SELECT coalesce(jsonb_agg(DISTINCT name ORDER BY name), '[]'::jsonb) INTO retired
            FROM jsonb_array_elements_text(
                coalesce(row_data.fields->'active', row_data.fields)
                    || coalesce(row_data.fields->'inactive','[]'::jsonb)
            ) AS f(name)
            WHERE NOT chosen ? name;
            row_data.fields := jsonb_build_object('active', chosen, 'inactive', retired);
        END IF;
        UPDATE public.translation_settings s
        SET fields = row_data.fields, is_active = coalesce((entry->>'is_active')::boolean, s.is_active),
            updated_at = CURRENT_TIMESTAMP
        WHERE s.id = row_data.id RETURNING * INTO row_data;
        moved := moved || jsonb_build_array(shop.pricing_locales_setting_document(row_data, kind, false));
    END LOOP;

    FOR kind IN SELECT value FROM jsonb_array_elements_text(body->'delete') LOOP
        UPDATE public.translation_settings s SET deleted_at = CURRENT_TIMESTAMP, updated_at = CURRENT_TIMESTAMP
        WHERE s.entity_type = t || ':' || kind AND s.deleted_at IS NULL;
        IF NOT FOUND THEN PERFORM shop.reject(404); END IF;
        gone := gone || jsonb_build_array(kind);
    END LOOP;

    RETURN jsonb_build_object('created', made, 'updated', moved,
        'deleted', jsonb_build_object('ids', gone, 'object', 'translation_settings', 'deleted', true));
END;
$$;

CREATE FUNCTION shop.pricing_locales_entity_rows(t text, kind text)
RETURNS TABLE (id text, reference_id text, document jsonb)
LANGUAGE sql STABLE SET search_path = pg_catalog AS $$
    SELECT coalesce(p.metadata->>'external_id',p.id), p.id, jsonb_build_object('title',p.title)
    FROM public.product p
    WHERE kind = 'product' AND p.metadata->>'tenant' = t AND p.deleted_at IS NULL
    UNION ALL
    SELECT coalesce(v.metadata->>'external_id',
            CASE WHEN t = 'demo' THEN v.id ELSE substr(v.id,length(t) + 2) END),
        v.id, jsonb_build_object('title',v.title,'material',v.material)
    FROM public.product_variant v JOIN public.product p ON p.id = v.product_id
    WHERE kind = 'product_variant' AND p.metadata->>'tenant' = t AND p.deleted_at IS NULL AND v.deleted_at IS NULL
    UNION ALL
    SELECT CASE WHEN t = 'demo' THEN c.id ELSE substr(c.id,length(t) + 2) END,
        c.id, jsonb_build_object('title',c.title,'name',c.title)
    FROM public.product_collection c
    WHERE kind IN ('collection','product_collection') AND c.metadata->>'tenant' = t AND c.deleted_at IS NULL
    UNION ALL
    SELECT CASE WHEN t = 'demo' THEN c.id ELSE substr(c.id,length(t) + 2) END,
        c.id, jsonb_build_object('name',c.name,'description',c.description)
    FROM public.product_category c
    WHERE kind IN ('category','product_category') AND c.metadata->>'tenant' = t AND c.deleted_at IS NULL
    UNION ALL
    SELECT shop.pricing_campaigns_external(t,c.id), c.id, jsonb_build_object('title',c.name)
    FROM public.promotion_campaign c
    WHERE kind = 'campaign' AND c.deleted_at IS NULL
      AND c.id = shop.pid(t, shop.pricing_campaigns_external(t,c.id))
      AND shop.pricing_campaigns_handle(shop.pricing_campaigns_external(t,c.id))
    UNION ALL
    SELECT coalesce(r.metadata->>'external_id',r.id), r.id, jsonb_build_object('name',r.name)
    FROM public.region r
    WHERE kind = 'region' AND r.metadata->>'tenant' = t AND r.deleted_at IS NULL;
$$;

CREATE FUNCTION shop.pricing_locales_active_fields(t text, kind text) RETURNS text[]
LANGUAGE sql STABLE SET search_path = pg_catalog AS $$
    SELECT ARRAY(SELECT value FROM jsonb_array_elements_text(coalesce(s.fields->'active',s.fields)))
    FROM public.translation_settings s
    WHERE s.entity_type = t || ':' || kind AND s.deleted_at IS NULL AND s.is_active;
$$;

CREATE FUNCTION shop.api_localecfg_entities(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path = pg_catalog AS $$
DECLARE
    kind text := body->>'type';
    ids text[];
    active_fields text[];
    page_limit integer;
    page_offset integer;
BEGIN
    IF jsonb_typeof(body) IS DISTINCT FROM 'object'
        OR body - ARRAY['type','id','limit','offset'] <> '{}'
        OR jsonb_typeof(body->'type') IS DISTINCT FROM 'string'
        OR kind COLLATE "C" !~ '^[a-z][a-z0-9_]{0,31}$'
        OR (body ? 'limit' AND jsonb_typeof(body->'limit') <> 'string')
        OR (body ? 'offset' AND jsonb_typeof(body->'offset') <> 'string')
    THEN PERFORM shop.reject(400); END IF;

    ids := shop.pricing_locales_values(body->'id', 4);
    IF EXISTS (SELECT FROM unnest(ids) AS i(id) WHERE id COLLATE "C" !~ '^[a-z0-9_-]{1,64}$')
    THEN PERFORM shop.reject(400); END IF;
    page_limit := shop.pricing_locales_page(body->>'limit', 20, 1, 20);
    page_offset := shop.pricing_locales_page(body->>'offset', 0, 0, 10000);
    IF shop.pricing_locales_registry(kind) IS NULL THEN RETURN '{"data":[],"count":0}'::jsonb; END IF;

    active_fields := shop.pricing_locales_active_fields(t, kind);
    RETURN (
        WITH matched AS (
            SELECT r.* FROM shop.pricing_locales_entity_rows(t, kind) r
            WHERE active_fields IS NOT NULL AND (cardinality(ids) = 0 OR r.id = ANY(ids))
        ), page AS (
            SELECT * FROM matched ORDER BY id LIMIT page_limit OFFSET page_offset
        ), documents AS (
            SELECT p.id, jsonb_build_object('id', p.id) || shop.pricing_locales_project(p.document, active_fields)
                || jsonb_build_object('translations', coalesce((
                    SELECT jsonb_agg(tr.document ORDER BY tr.code)
                    FROM (
                        SELECT loc.locale_code AS code,
                            shop.pricing_locales_project(loc.translations, active_fields) AS document
                        FROM public.translation loc
                        WHERE loc.reference = kind AND loc.reference_id = p.reference_id AND loc.deleted_at IS NULL
                            AND shop.pricing_locales_registered(t, loc.locale_code)
                            AND loc.translations ?| active_fields
                    ) AS tr
                ), '[]'::jsonb)) AS document
            FROM page p
        )
        SELECT jsonb_build_object('data', coalesce(jsonb_agg(document ORDER BY id), '[]'::jsonb),
            'count', (SELECT count(*) FROM matched), 'offset', page_offset, 'limit', page_limit)
        FROM documents
    );
END;
$$;

CREATE FUNCTION shop.api_localecfg_statistics(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path = pg_catalog AS $$
DECLARE
    kinds text[];
    locales text[];
BEGIN
    IF jsonb_typeof(body) IS DISTINCT FROM 'object' OR body - ARRAY['entity_types','locales'] <> '{}'
        OR NOT (body ?& ARRAY['entity_types','locales'])
    THEN PERFORM shop.reject(400); END IF;

    kinds := shop.pricing_locales_values(body->'entity_types', 8);
    locales := shop.pricing_locales_values(body->'locales', 8);
    IF EXISTS (SELECT FROM unnest(kinds) AS k(kind) WHERE kind COLLATE "C" !~ '^[a-z][a-z0-9_]{0,31}$')
        OR EXISTS (SELECT FROM unnest(locales) AS l(code)
            WHERE code COLLATE "C" !~ '^[A-Za-z]{2,3}(-([A-Za-z]{2}|[0-9]{3}))?$')
    THEN PERFORM shop.reject(400); END IF;

    SELECT array_agg(lower(split_part(code,'-',1) COLLATE "C") ||
        CASE WHEN strpos(code,'-') > 0 THEN '-' || upper(split_part(code,'-',2) COLLATE "C") ELSE '' END)
    INTO locales FROM unnest(locales) AS l(code);
    IF cardinality(locales) <> (SELECT count(DISTINCT code) FROM unnest(locales) AS l(code))
    THEN PERFORM shop.reject(400); END IF;

    RETURN (
        WITH wanted AS (
            SELECT kind, shop.pricing_locales_active_fields(t,kind) AS fields FROM unnest(kinds) AS k(kind)
        ), entries AS (
            SELECT w.kind, f.name, r.reference_id
            FROM wanted w
            CROSS JOIN LATERAL unnest(w.fields) AS f(name)
            CROSS JOIN LATERAL shop.pricing_locales_entity_rows(t,w.kind) r
        ), cells AS (
            SELECT k.kind, l.code, count(e.name) AS total,
                count(*) FILTER (WHERE tr.translations ? e.name) AS done
            FROM unnest(kinds) AS k(kind) CROSS JOIN unnest(locales) AS l(code)
            LEFT JOIN entries e ON e.kind = k.kind
            LEFT JOIN public.translation tr ON tr.reference = e.kind AND tr.reference_id = e.reference_id
                AND tr.locale_code = l.code AND tr.deleted_at IS NULL
            GROUP BY k.kind, l.code
        ), by_locale AS (
            SELECT code, jsonb_object_agg(kind, jsonb_build_object('total', total, 'translated', done,
                'missing', total - done, 'coverage',
                CASE WHEN total = 0 THEN 0 ELSE round(done::numeric * 100 / total, 2) END)) AS doc
            FROM cells GROUP BY code
        ), by_kind AS (
            SELECT kind, jsonb_build_object('expected',sum(total),'translated',sum(done),'missing',sum(total-done),
                'by_locale',jsonb_object_agg(code,jsonb_build_object('expected',total,
                    'translated',done,'missing',total-done))) AS doc
            FROM cells GROUP BY kind
        )
        SELECT coalesce((SELECT jsonb_object_agg(kind,doc) FROM by_kind), '{}'::jsonb)
            || jsonb_build_object('statistics', (SELECT jsonb_object_agg(code,doc) FROM by_locale))
    );
END;
$$;
