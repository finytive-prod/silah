-- Adds explicit masjid association consent columns to public.memberships.
-- Sandha contributions are enabled only for members who explicitly consent.
ALTER TABLE public.memberships
  ADD COLUMN IF NOT EXISTS is_associated boolean NOT NULL DEFAULT false,
  ADD COLUMN IF NOT EXISTS association_consent_at timestamptz NULL;
