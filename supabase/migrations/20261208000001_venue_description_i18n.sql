-- Mekan açıklamasının İngilizce / Rusça / Almanca sürümleri: {"en":"...","ru":"...","de":"..."}
alter table public.venues add column if not exists description_i18n jsonb not null default '{}'::jsonb;
alter table public.venues add constraint venues_description_i18n_object check (jsonb_typeof(description_i18n) = 'object');
