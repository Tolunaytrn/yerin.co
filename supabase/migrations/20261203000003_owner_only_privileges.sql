-- Yalnızca işletme sahibine/admin'e açık fonksiyonlar girişsiz çağrılamasın
revoke execute on function public.set_staff_pin(text, text) from public, anon;
revoke execute on function public.has_staff_pin(text) from public, anon;
grant execute on function public.set_staff_pin(text, text) to authenticated;
grant execute on function public.has_staff_pin(text) to authenticated;
