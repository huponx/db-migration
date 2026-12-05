-- A provider spec says what the provider is about (`category`), so an app lists only the providers of its own kind of thing
-- (the electricity app lists electricity providers, not every account of the workspace). The seeded providers were created
-- without it and are never touched by the seed, so they get it here. The spec changes with the same version: no test of a
-- real login is lost (the category plays no part in how the provider is called).
UPDATE integration_providers SET spec = jsonb_set(spec, '{category}', '"electricity"') WHERE id = 'evn' AND NOT spec ? 'category';
UPDATE integration_providers SET spec = jsonb_set(spec, '{category}', '"building"') WHERE id = 'nozza' AND NOT spec ? 'category';
UPDATE integration_provider_spec_history h SET spec = p.spec FROM integration_providers p
  WHERE h.provider_id = p.id AND h.spec_version = p.spec_version AND p.id IN ('evn', 'nozza');
