-- yerin.co — tetikleyiciler (kontenjan, puan, koruma) ve RPC fonksiyonları
-- Not: uzak projede onay penceresi sorunu nedeniyle bu dosya 3 parça halinde uygulandı (logic_triggers, customer_rpc, staff_rpc, function_privileges); içerik aynıdır.

-- ───────────── Yardımcılar ─────────────
create or replace function public.tr_today()
returns date language sql stable set search_path = '' as $$
  select (now() at time zone 'Europe/Istanbul')::date;
$$;

create or replace function public.venue_flow_type(p_category text)
returns text language sql stable set search_path = '' as $$
  select coalesce(
    (select c.flow_type from public.categories c where c.id = p_category),
    case when p_category in ('restaurant','nail','beach','boat') then p_category else 'nail' end
  );
$$;

create or replace function public.touch_updated_at()
returns trigger language plpgsql set search_path = '' as $$
begin
  new.updated_at := now();
  return new;
end;
$$;

create trigger venues_touch before update on public.venues for each row execute function public.touch_updated_at();
create trigger venue_private_touch before update on public.venue_private for each row execute function public.touch_updated_at();
create trigger bookings_touch before update on public.bookings for each row execute function public.touch_updated_at();

-- ───────────── Kontenjan: rezervasyon eklenince/iptal edilince/silinince ─────────────
-- p_dir = -1 : kontenjandan düş, +1 : kontenjanı geri ver
create or replace function public.apply_booking_inventory(b public.bookings, p_dir int)
returns void language plpgsql security definer set search_path = '' as $$
declare
  v_key text;
  v_cur int;
  v_pax int;
begin
  if b.category in ('restaurant','nail') then
    if b.time is null or b.time = '' then return; end if;
    v_key := case when b.category = 'nail'
                  then b.date::text || '|' || coalesce(b.specialist,'') || '|' || b.time
                  else b.date::text || '|' || b.time end;
    select coalesce((v.slot_quotas ->> v_key)::int, v.default_slot_quota) into v_cur
    from public.venues v where v.id = b.venue_id for update;
    if not found then return; end if;
    update public.venues
      set slot_quotas = jsonb_set(slot_quotas, array[v_key], to_jsonb(greatest(0, v_cur + p_dir)), true)
      where id = b.venue_id;
  elsif b.category = 'beach' then
    if coalesce(b.service_id,'') = '' then return; end if;
    v_key := b.date::text || '|' || b.service_id;
    select coalesce((v.daily_sold ->> v_key)::int, 0) into v_cur
    from public.venues v where v.id = b.venue_id for update;
    if not found then return; end if;
    update public.venues
      set daily_sold = jsonb_set(daily_sold, array[v_key], to_jsonb(greatest(0, v_cur - p_dir)), true)
      where id = b.venue_id;
  elsif b.category = 'boat' then
    v_key := b.date::text;
    v_pax := coalesce(b.adults,1) + coalesce(b.children,0);
    select coalesce((v.daily_booked ->> v_key)::int, 0) into v_cur
    from public.venues v where v.id = b.venue_id for update;
    if not found then return; end if;
    update public.venues
      set daily_booked = jsonb_set(daily_booked, array[v_key], to_jsonb(greatest(0, v_cur - p_dir * v_pax)), true)
      where id = b.venue_id;
  end if;
end;
$$;

create or replace function public.bookings_inventory_trg()
returns trigger language plpgsql security definer set search_path = '' as $$
declare
  v_old_active boolean;
  v_new_active boolean;
  v_changed boolean;
begin
  if coalesce(current_setting('yerin.skip_inventory', true), '') = 'on' then
    return null;
  end if;
  if tg_op = 'INSERT' then
    if new.status <> 'rejected' then perform public.apply_booking_inventory(new, -1); end if;
  elsif tg_op = 'DELETE' then
    if old.status <> 'rejected' and old.date >= public.tr_today() then
      perform public.apply_booking_inventory(old, 1);
    end if;
  else
    v_old_active := old.status <> 'rejected';
    v_new_active := new.status <> 'rejected';
    v_changed := (old.venue_id, old.category, old.date, old.time, old.specialist, old.service_id, old.adults, old.children)
                 is distinct from
                 (new.venue_id, new.category, new.date, new.time, new.specialist, new.service_id, new.adults, new.children);
    if v_old_active and (not v_new_active or v_changed) then
      perform public.apply_booking_inventory(old, 1);
    end if;
    if v_new_active and (not v_old_active or v_changed) then
      perform public.apply_booking_inventory(new, -1);
    end if;
  end if;
  return null;
end;
$$;

create trigger bookings_inventory
  after insert or update or delete on public.bookings
  for each row execute function public.bookings_inventory_trg();

-- ───────────── Puan: değerlendirme eklenince/silinince işletme ortalaması ─────────────
create or replace function public.bookings_rating_trg()
returns trigger language plpgsql security definer set search_path = '' as $$
declare
  v_old_sum int := case when old.rated then old.rating else 0 end;
  v_new_sum int := case when new.rated then new.rating else 0 end;
  v_cnt int := (case when new.rated then 1 else 0 end) - (case when old.rated then 1 else 0 end);
begin
  if coalesce(current_setting('yerin.skip_inventory', true), '') = 'on' then
    return null;
  end if;
  if v_new_sum <> v_old_sum or v_cnt <> 0 then
    update public.venues
      set rating_sum = greatest(0, rating_sum + (v_new_sum - v_old_sum)),
          rating_count = greatest(0, rating_count + v_cnt)
      where id = new.venue_id;
  end if;
  return null;
end;
$$;

create trigger bookings_rating
  after update of rated, rating on public.bookings
  for each row execute function public.bookings_rating_trg();

-- ───────────── Koruma: API üzerinden değiştirilemeyecek alanlar ─────────────
create or replace function public.venues_guard_trg()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if current_user in ('anon','authenticated') and not public.is_admin() then
    new.id := old.id;
    new.active := old.active;
    new.featured := old.featured;
    new.board_enabled := old.board_enabled;
    new.accounting_enabled := old.accounting_enabled;
    new.rating_sum := old.rating_sum;
    new.rating_count := old.rating_count;
    new.category := old.category;
    new.created_at := old.created_at;
  end if;
  return new;
end;
$$;
create trigger venues_guard before update on public.venues for each row execute function public.venues_guard_trg();

create or replace function public.venue_private_guard_trg()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if current_user in ('anon','authenticated') then
    -- PIN yalnızca set_staff_pin(), sahiplik yalnızca admin edge fonksiyonu ile değişir
    new.staff_pin_hash := old.staff_pin_hash;
    new.venue_id := old.venue_id;
    if not public.is_admin() then
      new.owner_id := old.owner_id;
      new.owner_email := old.owner_email;
    end if;
  end if;
  return new;
end;
$$;
create trigger venue_private_guard before update on public.venue_private for each row execute function public.venue_private_guard_trg();

create or replace function public.bookings_guard_trg()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if current_user in ('anon','authenticated') then
    new.id := old.id;
    new.venue_id := old.venue_id;
    new.customer_token := old.customer_token;
    new.created_at := old.created_at;
    -- işletme değerlendirme ekleyemez, yalnızca silebilir
    if new.rated and not old.rated then new.rated := false; new.rating := 0; end if;
    if new.rated and new.rating <> old.rating then new.rating := old.rating; end if;
  end if;
  return new;
end;
$$;
create trigger bookings_guard before update on public.bookings for each row execute function public.bookings_guard_trg();

-- ───────────── Müşteri RPC'leri ─────────────
create or replace function public.create_booking(p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  v public.venues;
  v_flow text;
  v_date date;
  v_time text := coalesce(nullif(trim(p ->> 'time'),''), '');
  v_name text := trim(coalesce(p ->> 'customer_name',''));
  v_phone text := regexp_replace(coalesce(p ->> 'customer_phone',''), '\D', '', 'g');
  v_note text := left(trim(coalesce(p ->> 'custom_note','')), 500);
  v_spec text := trim(coalesce(p ->> 'specialist',''));
  v_area text := trim(coalesce(p ->> 'area',''));
  v_lang text := coalesce(p ->> 'customer_lang','tr');
  v_adults int := greatest(1, least(50, coalesce((p ->> 'adults')::int, 1)));
  v_guests int := greatest(1, least(50, coalesce((p ->> 'guests')::int, v_adults)));
  v_children int := greatest(0, least(10, coalesce((p ->> 'children')::int, 0)));
  v_child_ages int[];
  v_item jsonb;
  v_key text;
  v_quota int;
  v_sold int;
  v_booked int;
  v_transfer boolean;
  v_row public.bookings;
begin
  select * into v from public.venues where id = p ->> 'venue_id' for update;
  if not found or not v.active then raise exception 'venue_unavailable'; end if;

  begin
    v_date := (p ->> 'date')::date;
  exception when others then
    raise exception 'invalid_date';
  end;
  if v_date is null or v_date < public.tr_today() or v_date > public.tr_today() + 365 then
    raise exception 'invalid_date';
  end if;
  if v_date = any(v.closed_dates) then raise exception 'day_closed'; end if;

  if char_length(v_name) < 3 or char_length(v_name) > 80 then raise exception 'invalid_name'; end if;
  if v_phone like '00%' then v_phone := substr(v_phone, 3); end if;
  if char_length(v_phone) = 11 and v_phone like '0%' then v_phone := '90' || substr(v_phone, 2);
  elsif char_length(v_phone) = 10 and v_phone like '5%' then v_phone := '90' || v_phone; end if;
  if char_length(v_phone) < 10 or char_length(v_phone) > 15 then raise exception 'invalid_phone'; end if;
  if v_lang not in ('tr','en','ru','de') then v_lang := 'tr'; end if;

  if (select count(*) from public.bookings b
      where b.customer_phone = v_phone and b.created_at > now() - interval '10 minutes') >= 3 then
    raise exception 'rate_limited';
  end if;

  v_flow := public.venue_flow_type(v.category);

  select e into v_item from jsonb_array_elements(v.menu_items) e
    where e ->> 'id' = coalesce(p ->> 'service_id','') limit 1;
  if v_item is null then v_item := v.menu_items -> 0; end if;

  select coalesce(array_agg(least(17, greatest(0, x::int))), '{}') into v_child_ages
  from (select jsonb_array_elements_text(coalesce(p -> 'child_ages','[]'::jsonb)) x limit v_children) s;

  if v_flow in ('restaurant','nail') then
    if v_time = '' or not (v_time = any(v.time_slots)) then raise exception 'invalid_time'; end if;
    if v_date = public.tr_today()
       and v_time <= to_char(now() at time zone 'Europe/Istanbul', 'HH24:MI') then
      raise exception 'slot_past';
    end if;
    if v_flow = 'nail' then
      if v_spec <> '' and not (v_spec = any(v.specialists)) then raise exception 'invalid_specialist'; end if;
      v_area := '';
      v_key := v_date::text || '|' || v_spec || '|' || v_time;
    else
      v_spec := '';
      if v_area <> '' and (not (v_area = any(v.areas)) or v_area = any(v.closed_areas)) then
        raise exception 'area_closed';
      end if;
      v_key := v_date::text || '|' || v_time;
    end if;
    v_quota := coalesce((v.slot_quotas ->> v_key)::int, v.default_slot_quota);
    if v_quota <= 0 then raise exception 'slot_full'; end if;
  elsif v_flow = 'beach' then
    if v_item is null then raise exception 'invalid_service'; end if;
    v_sold := coalesce((v.daily_sold ->> (v_date::text || '|' || (v_item ->> 'id')))::int, 0);
    if v_sold >= coalesce((v_item ->> 'stock')::int, 10) then raise exception 'sold_out'; end if;
    v_spec := ''; v_area := ''; v_time := '12:00';
  else -- boat
    if v_item is null then raise exception 'invalid_service'; end if;
    v_booked := coalesce((v.daily_booked ->> v_date::text)::int, 0);
    if v.capacity_total - v_booked < v_adults + v_children then raise exception 'capacity_full'; end if;
    v_spec := ''; v_area := ''; v_time := '12:00';
  end if;

  v_transfer := v_flow = 'boat' and v.transfer_enabled and coalesce((p ->> 'transfer')::boolean, false);

  insert into public.bookings (
    venue_id, venue_name, category, date, time, guests, adults, children, child_ages,
    area, service_id, service_name, service_price, specialist, transfer, hotel_name,
    custom_note, customer_name, customer_phone, customer_lang, summary, status
  ) values (
    v.id, v.name, v_flow, v_date, v_time,
    case when v_flow = 'boat' then v_adults + v_children else v_guests end,
    case when v_flow = 'boat' then v_adults else v_guests end,
    v_children, v_child_ages,
    v_area, coalesce(v_item ->> 'id',''), coalesce(v_item ->> 'name',''), coalesce(v_item ->> 'price',''),
    v_spec, v_transfer,
    case when v_transfer then left(trim(coalesce(p ->> 'hotel_name','')), 120) else '' end,
    v_note, v_name, v_phone, v_lang, left(coalesce(p ->> 'summary',''), 400), 'pending'
  ) returning * into v_row;

  return to_jsonb(v_row);
end;
$$;

create or replace function public.get_customer_bookings(p_items jsonb)
returns jsonb language sql stable security definer set search_path = '' as $$
  select coalesce(jsonb_agg(to_jsonb(b) order by b.created_at desc), '[]'::jsonb)
  from public.bookings b
  join (
    select i ->> 'id' as id, i ->> 'token' as token
    from jsonb_array_elements(coalesce(p_items,'[]'::jsonb)) i
    limit 100
  ) req on req.id = b.id and req.token = b.customer_token::text;
$$;

create or replace function public.cancel_customer_booking(p_id text, p_token text)
returns boolean language plpgsql security definer set search_path = '' as $$
begin
  update public.bookings
    set status = 'rejected'
    where id = p_id and customer_token::text = p_token and status <> 'rejected';
  return found;
end;
$$;

create or replace function public.rate_customer_booking(p_id text, p_token text, p_stars int, p_review text)
returns boolean language plpgsql security definer set search_path = '' as $$
begin
  if p_stars is null or p_stars < 1 or p_stars > 5 then raise exception 'invalid_rating'; end if;
  update public.bookings
    set rated = true, rating = p_stars, private_review = left(trim(coalesce(p_review,'')), 1000)
    where id = p_id and customer_token::text = p_token and status = 'approved' and not rated;
  return found;
end;
$$;

-- ───────────── Personel PIN girişi ─────────────
create or replace function public.staff_login(p_email text, p_pin text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  v_email text := lower(trim(coalesce(p_email,'')));
  v_vp public.venue_private;
  v_active boolean;
  v_token uuid;
  v_exp timestamptz;
begin
  if (select count(*) from public.staff_login_attempts a
      where lower(a.email) = v_email and not a.success and a.created_at > now() - interval '15 minutes') >= 5 then
    raise exception 'too_many_attempts';
  end if;

  select vp.* into v_vp from public.venue_private vp where lower(vp.owner_email) = v_email;
  select v.active into v_active from public.venues v where v.id = v_vp.venue_id;

  if v_vp.venue_id is null or not coalesce(v_active,false) or v_vp.staff_pin_hash is null
     or coalesce(p_pin,'') !~ '^\d{4}$'
     or extensions.crypt(p_pin, v_vp.staff_pin_hash) <> v_vp.staff_pin_hash then
    insert into public.staff_login_attempts (email, success) values (v_email, false);
    raise exception 'invalid_credentials';
  end if;

  insert into public.staff_login_attempts (email, success) values (v_email, true);
  delete from public.staff_sessions where expires_at < now();
  delete from public.staff_login_attempts where created_at < now() - interval '7 days';
  insert into public.staff_sessions (venue_id) values (v_vp.venue_id) returning token, expires_at into v_token, v_exp;
  return jsonb_build_object('token', v_token, 'venue_id', v_vp.venue_id, 'expires_at', v_exp);
end;
$$;

create or replace function public.staff_logout(p_token text)
returns void language sql security definer set search_path = '' as $$
  delete from public.staff_sessions where token::text = p_token;
$$;

-- Personel oturumunun hâlâ geçerli olup olmadığını döndürür (venue_id veya null)
create or replace function public.staff_session_venue()
returns text language sql stable security definer set search_path = '' as $$
  select public.staff_venue_id();
$$;

create or replace function public.set_staff_pin(p_venue_id text, p_pin text)
returns boolean language plpgsql security definer set search_path = '' as $$
begin
  if not public.can_own_venue(p_venue_id) then raise exception 'forbidden'; end if;
  if coalesce(p_pin,'') <> '' and p_pin !~ '^\d{4}$' then raise exception 'invalid_pin'; end if;
  update public.venue_private
    set staff_pin_hash = case when coalesce(p_pin,'') = '' then null
                              else extensions.crypt(p_pin, extensions.gen_salt('bf', 8)) end
    where venue_id = p_venue_id;
  delete from public.staff_sessions where venue_id = p_venue_id;
  return true;
end;
$$;

create or replace function public.has_staff_pin(p_venue_id text)
returns boolean language sql stable security definer set search_path = '' as $$
  select public.can_own_venue(p_venue_id)
     and exists (select 1 from public.venue_private vp where vp.venue_id = p_venue_id and vp.staff_pin_hash is not null);
$$;

-- ───────────── Yetkiler ─────────────
revoke execute on function public.apply_booking_inventory(public.bookings, int) from public, anon, authenticated;
revoke execute on function public.bookings_inventory_trg() from public, anon, authenticated;
revoke execute on function public.bookings_rating_trg() from public, anon, authenticated;
revoke execute on function public.venues_guard_trg() from public, anon, authenticated;
revoke execute on function public.venue_private_guard_trg() from public, anon, authenticated;
revoke execute on function public.bookings_guard_trg() from public, anon, authenticated;

grant execute on function public.create_booking(jsonb) to anon, authenticated;
grant execute on function public.get_customer_bookings(jsonb) to anon, authenticated;
grant execute on function public.cancel_customer_booking(text, text) to anon, authenticated;
grant execute on function public.rate_customer_booking(text, text, int, text) to anon, authenticated;
grant execute on function public.staff_login(text, text) to anon, authenticated;
grant execute on function public.staff_logout(text) to anon, authenticated;
grant execute on function public.staff_session_venue() to anon, authenticated;
grant execute on function public.set_staff_pin(text, text) to authenticated;
grant execute on function public.has_staff_pin(text) to authenticated;
