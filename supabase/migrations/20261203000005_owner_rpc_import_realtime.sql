-- Sahip için tek alan güncelleyen sayaç fonksiyonları, Firebase içe aktarma ve realtime yayın

create or replace function public.set_slot_quota(p_venue_id text, p_key text, p_value int)
returns void language plpgsql security definer set search_path = '' as $$
begin
  if not public.can_own_venue(p_venue_id) then raise exception 'forbidden'; end if;
  update public.venues
    set slot_quotas = jsonb_set(slot_quotas, array[p_key], to_jsonb(greatest(0, least(1000, coalesce(p_value,0)))), true)
    where id = p_venue_id;
end;
$$;

create or replace function public.set_daily_booked(p_venue_id text, p_date date, p_value int)
returns void language plpgsql security definer set search_path = '' as $$
begin
  if not public.can_own_venue(p_venue_id) then raise exception 'forbidden'; end if;
  update public.venues
    set daily_booked = jsonb_set(daily_booked, array[p_date::text], to_jsonb(greatest(0, coalesce(p_value,0))), true)
    where id = p_venue_id;
end;
$$;

-- Firebase'den toplu aktarım (yalnızca admin). Kontenjan tetikleyicileri devre dışı: sayaçlar olduğu gibi taşınır.
create or replace function public.admin_import(p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  n_cat int := 0; n_area int := 0; n_venue int := 0; n_priv int := 0; n_book int := 0; n_tel int := 0;
  r jsonb;
begin
  if not public.is_admin() then raise exception 'forbidden'; end if;
  perform set_config('yerin.skip_inventory', 'on', true);

  insert into public.categories
    select * from jsonb_populate_recordset(null::public.categories, coalesce(p -> 'categories','[]'))
    on conflict (id) do nothing;
  get diagnostics n_cat = row_count;

  insert into public.area_options
    select * from jsonb_populate_recordset(null::public.area_options, coalesce(p -> 'area_options','[]'))
    on conflict (name) do nothing;
  get diagnostics n_area = row_count;

  insert into public.venues
    select * from jsonb_populate_recordset(null::public.venues, coalesce(p -> 'venues','[]'))
    on conflict (id) do nothing;
  get diagnostics n_venue = row_count;

  for r in select * from jsonb_array_elements(coalesce(p -> 'venue_private','[]')) loop
    insert into public.venue_private (venue_id, owner_email, staff_pin_hash, guest_notes, accounting)
    values (
      r ->> 'venue_id',
      lower(coalesce(r ->> 'owner_email','')),
      case when coalesce(r ->> 'staff_pin','') ~ '^\d{4}$'
           then extensions.crypt(r ->> 'staff_pin', extensions.gen_salt('bf', 8)) end,
      coalesce(r -> 'guest_notes','{}'),
      coalesce(r -> 'accounting','{"ledger":[],"cari":[],"staff":[]}')
    ) on conflict (venue_id) do nothing;
    if found then n_priv := n_priv + 1; end if;
  end loop;

  insert into public.bookings
    select * from jsonb_populate_recordset(null::public.bookings, coalesce(p -> 'bookings','[]'))
    on conflict (id) do nothing;
  get diagnostics n_book = row_count;

  insert into public.telemetry_events (event, ts, date, hour, lang, data)
    select x.event, x.ts, x.date, x.hour, x.lang, x.data
    from jsonb_to_recordset(coalesce(p -> 'telemetry','[]')) as x(event text, ts timestamptz, date date, hour text, lang text, data jsonb);
  get diagnostics n_tel = row_count;

  return jsonb_build_object('categories', n_cat, 'area_options', n_area, 'venues', n_venue,
                            'venue_private', n_priv, 'bookings', n_book, 'telemetry', n_tel);
end;
$$;

revoke execute on function public.set_slot_quota(text, text, int) from public, anon;
revoke execute on function public.set_daily_booked(text, date, int) from public, anon;
revoke execute on function public.admin_import(jsonb) from public, anon;
grant execute on function public.set_slot_quota(text, text, int) to authenticated;
grant execute on function public.set_daily_booked(text, date, int) to authenticated;
grant execute on function public.admin_import(jsonb) to authenticated;

-- Canlı güncelleme (RLS'e tabi)
alter publication supabase_realtime add table public.venues, public.categories, public.area_options, public.bookings;
