-- yerin.co — temel şema, yetki yardımcıları ve RLS kuralları

create extension if not exists pgcrypto with schema extensions;

-- ───────────────────────── Tablolar ─────────────────────────

create table public.app_admins (
  user_id uuid primary key references auth.users(id) on delete cascade,
  created_at timestamptz not null default now()
);

create table public.categories (
  id text primary key,
  icon text not null default '📌',
  name text not null,
  name_en text,
  name_ru text,
  name_de text,
  flow_type text not null default 'nail' check (flow_type in ('restaurant','nail','beach','boat')),
  sort_order int not null default 0,
  created_at timestamptz not null default now()
);

create table public.area_options (
  name text primary key,
  sort_order int not null default 0
);

-- Herkese açık işletme bilgileri (vitrin + müsaitlik)
create table public.venues (
  id text primary key default ('v_' || replace(gen_random_uuid()::text,'-','')),
  name text not null check (char_length(name) between 1 and 120),
  category text references public.categories(id) on update cascade on delete set null,
  city text not null default 'Antalya',
  district text not null default '',
  whatsapp text not null default '',
  website_url text not null default '',
  instagram_url text not null default '',
  google_map_url text not null default '',
  google_reviews_url text not null default '',
  description text not null default '',
  booking_rule text not null default '',
  image text not null default '',
  voucher_image text not null default '',
  active boolean not null default true,
  featured boolean not null default false,
  transfer_enabled boolean not null default true,
  board_enabled boolean not null default true,
  accounting_enabled boolean not null default true,
  rating_sum numeric not null default 5,
  rating_count int not null default 1,
  default_slot_quota int not null default 5 check (default_slot_quota >= 0),
  capacity_total int not null default 50 check (capacity_total >= 0),
  time_slots text[] not null default '{}',
  areas text[] not null default '{}',
  closed_areas text[] not null default '{}',
  closed_dates date[] not null default '{}',
  specialists text[] not null default '{}',
  menu_items jsonb not null default '[]'::jsonb,
  -- müsaitlik sayaçları: yalnızca sunucu tetikleyicileri veya işletme sahibi değiştirir
  slot_quotas jsonb not null default '{}'::jsonb,
  daily_sold jsonb not null default '{}'::jsonb,
  daily_booked jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

-- Gizli işletme verisi: sahip e-postası, personel PIN'i, CRM notları, muhasebe
create table public.venue_private (
  venue_id text primary key references public.venues(id) on delete cascade,
  owner_id uuid references auth.users(id) on delete set null,
  owner_email text not null default '',
  staff_pin_hash text,
  guest_notes jsonb not null default '{}'::jsonb,
  accounting jsonb not null default '{"ledger":[],"cari":[],"staff":[]}'::jsonb,
  updated_at timestamptz not null default now()
);
create unique index venue_private_owner_email_uq on public.venue_private (lower(owner_email)) where owner_email <> '';
create index venue_private_owner_id_idx on public.venue_private (owner_id);

create table public.bookings (
  id text primary key default ('bk_' || replace(gen_random_uuid()::text,'-','')),
  customer_token uuid not null default gen_random_uuid(),
  pass_code text not null default ('YR-' || (100000 + floor(random()*900000))::int::text),
  venue_id text not null references public.venues(id) on delete cascade,
  venue_name text not null default '',
  category text not null check (category in ('restaurant','nail','beach','boat')),
  date date not null,
  time text not null default '12:00',
  guests int not null default 1 check (guests between 0 and 500),
  adults int not null default 1 check (adults between 0 and 500),
  children int not null default 0 check (children between 0 and 100),
  child_ages int[] not null default '{}',
  area text not null default '',
  service_id text not null default '',
  service_name text not null default '',
  service_price text not null default '',
  specialist text not null default '',
  transfer boolean not null default false,
  hotel_name text not null default '',
  custom_note text not null default '',
  customer_name text not null check (char_length(customer_name) between 1 and 120),
  customer_phone text not null default '',
  customer_lang text not null default 'tr',
  summary text not null default '',
  status text not null default 'pending' check (status in ('pending','approved','rejected')),
  checked_in boolean not null default false,
  is_walk_in boolean not null default false,
  is_test_booking boolean not null default false,
  pay_status text not null default 'unpaid' check (pay_status in ('unpaid','deposit','paid')),
  paid_amount numeric not null default 0 check (paid_amount >= 0),
  total_bill_amount numeric not null default 0 check (total_bill_amount >= 0),
  paid_date date,
  pay_method text not null default 'Nakit',
  rated boolean not null default false,
  rating int not null default 0 check (rating between 0 and 5),
  private_review text not null default '',
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index bookings_venue_date_idx on public.bookings (venue_id, date);
create index bookings_phone_created_idx on public.bookings (customer_phone, created_at);

create table public.staff_sessions (
  token uuid primary key default gen_random_uuid(),
  venue_id text not null references public.venues(id) on delete cascade,
  created_at timestamptz not null default now(),
  expires_at timestamptz not null default (now() + interval '12 hours')
);
create index staff_sessions_venue_idx on public.staff_sessions (venue_id);

create table public.staff_login_attempts (
  id bigint generated always as identity primary key,
  email text not null,
  success boolean not null,
  created_at timestamptz not null default now()
);
create index staff_login_attempts_email_idx on public.staff_login_attempts (lower(email), created_at);

create table public.telemetry_events (
  id bigint generated always as identity primary key,
  event text not null check (char_length(event) <= 64),
  ts timestamptz not null default now(),
  date date not null default (now() at time zone 'Europe/Istanbul')::date,
  hour text not null default '',
  lang text not null default 'tr',
  data jsonb not null default '{}'::jsonb check (pg_column_size(data) < 4000)
);
create index telemetry_events_ts_idx on public.telemetry_events (ts desc);

-- ───────────────────────── Yetki yardımcıları ─────────────────────────

create or replace function public.is_admin()
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.app_admins a where a.user_id = (select auth.uid()));
$$;

create or replace function public.owns_venue(p_venue_id text)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (
    select 1 from public.venue_private vp
    where vp.venue_id = p_venue_id and vp.owner_id = (select auth.uid())
  );
$$;

-- Personel oturumu: istemci "x-staff-token" başlığıyla gönderir
create or replace function public.staff_venue_id()
returns text language plpgsql stable security definer set search_path = '' as $$
declare
  v_token text;
  v_venue text;
begin
  begin
    v_token := current_setting('request.headers', true)::json ->> 'x-staff-token';
  exception when others then
    return null;
  end;
  if v_token is null or v_token !~ '^[0-9a-fA-F-]{36}$' then
    return null;
  end if;
  select s.venue_id into v_venue
  from public.staff_sessions s
  join public.venues v on v.id = s.venue_id and v.active
  where s.token = v_token::uuid and s.expires_at > now();
  return v_venue;
end;
$$;

create or replace function public.can_own_venue(p_venue_id text)
returns boolean language sql stable security definer set search_path = '' as $$
  select public.is_admin() or public.owns_venue(p_venue_id);
$$;

create or replace function public.can_manage_venue(p_venue_id text)
returns boolean language sql stable security definer set search_path = '' as $$
  select public.is_admin() or public.owns_venue(p_venue_id) or public.staff_venue_id() = p_venue_id;
$$;

-- ───────────────────────── RLS ─────────────────────────

alter table public.app_admins enable row level security;
alter table public.categories enable row level security;
alter table public.area_options enable row level security;
alter table public.venues enable row level security;
alter table public.venue_private enable row level security;
alter table public.bookings enable row level security;
alter table public.staff_sessions enable row level security;
alter table public.staff_login_attempts enable row level security;
alter table public.telemetry_events enable row level security;

create policy "admins read self" on public.app_admins for select to authenticated
  using (user_id = (select auth.uid()));

create policy "categories readable" on public.categories for select to anon, authenticated using (true);
create policy "categories admin write" on public.categories for all to authenticated
  using ((select public.is_admin())) with check ((select public.is_admin()));

create policy "areas readable" on public.area_options for select to anon, authenticated using (true);
create policy "areas admin write" on public.area_options for all to authenticated
  using ((select public.is_admin())) with check ((select public.is_admin()));

create policy "venues readable" on public.venues for select to anon, authenticated using (true);
create policy "venues admin insert" on public.venues for insert to authenticated
  with check ((select public.is_admin()));
create policy "venues owner update" on public.venues for update to authenticated
  using (public.can_own_venue(id)) with check (public.can_own_venue(id));
create policy "venues admin delete" on public.venues for delete to authenticated
  using ((select public.is_admin()));

create policy "private owner read" on public.venue_private for select to authenticated
  using (public.can_own_venue(venue_id));
create policy "private admin insert" on public.venue_private for insert to authenticated
  with check ((select public.is_admin()));
create policy "private owner update" on public.venue_private for update to authenticated
  using (public.can_own_venue(venue_id)) with check (public.can_own_venue(venue_id));
create policy "private admin delete" on public.venue_private for delete to authenticated
  using ((select public.is_admin()));

-- Müşteriler rezervasyonlara yalnızca RPC fonksiyonlarıyla (id + gizli token) erişir
create policy "bookings manager read" on public.bookings for select to anon, authenticated
  using (public.can_manage_venue(venue_id));
create policy "bookings manager insert" on public.bookings for insert to anon, authenticated
  with check (public.can_manage_venue(venue_id));
create policy "bookings manager update" on public.bookings for update to anon, authenticated
  using (public.can_manage_venue(venue_id)) with check (public.can_manage_venue(venue_id));
create policy "bookings owner delete" on public.bookings for delete to authenticated
  using (public.can_own_venue(venue_id));

create policy "telemetry insert" on public.telemetry_events for insert to anon, authenticated with check (true);
create policy "telemetry admin read" on public.telemetry_events for select to authenticated
  using ((select public.is_admin()));
create policy "telemetry admin delete" on public.telemetry_events for delete to authenticated
  using ((select public.is_admin()));
-- staff_sessions / staff_login_attempts: politika yok -> yalnızca security definer fonksiyonlar erişir
