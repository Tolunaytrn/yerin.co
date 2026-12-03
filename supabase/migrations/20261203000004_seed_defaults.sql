-- Varsayılan kategoriler ve bölüm seçenekleri
insert into public.categories (id, icon, name, name_en, name_ru, name_de, flow_type, sort_order) values
  ('restaurant','🍷','Restoranlar','Restaurants','Рестораны','Restaurants','restaurant',1),
  ('nail','💅','Tırnak & Bakım','Beauty & Nails','Салоны красоты','Beauty & Nägel','nail',2),
  ('beach','🏖️','Beach Clublar','Beach Clubs','Пляжные клубы','Beach Clubs','beach',3),
  ('boat','🛥️','Tekne Turları','Boat Tours','Морские туры','Bootstouren','boat',4)
on conflict (id) do nothing;

insert into public.area_options (name, sort_order)
select name, ord from unnest(array[
  'Deniz Manzaralı Teras','Teras','Loca / VIP Loca','Sigara İçilen Alan','Sigarasız Alan','Balkon',
  'Açık Bahçe','Kış Bahçesi','İç Mekan','Ana Salon','Pencere Kenarı','Havuz Başı','İskele','Çatı Katı / Rooftop'
]) with ordinality as t(name, ord)
on conflict (name) do nothing;
