-- ===== products table + RLS (Run once in Supabase SQL Editor) =====
create table if not exists public.products (
  id          bigserial primary key,
  title       text not null,
  description text,
  price       numeric(12,2) default 0,
  images      text[] default '{}',
  seller_id   uuid,
  created_at  timestamptz default now()
);

alter table public.products enable row level security;

do $$
begin
  if not exists (select 1 from pg_policies where polname='public can read products' and tablename='products') then
    create policy "public can read products" on public.products
    for select to anon, authenticated using (true);
  end if;

  if not exists (select 1 from pg_policies where polname='auth users insert own products' and tablename='products') then
    create policy "auth users insert own products" on public.products
    for insert to authenticated with check (auth.uid() = seller_id);
  end if;

  if not exists (select 1 from pg_policies where polname='owners can modify products' and tablename='products') then
    create policy "owners can modify products" on public.products
    for update to authenticated using (auth.uid() = seller_id) with check (auth.uid() = seller_id);
  end if;

  if not exists (select 1 from pg_policies where polname='owners can delete products' and tablename='products') then
    create policy "owners can delete products" on public.products
    for delete to authenticated using (auth.uid() = seller_id);
  end if;
end
$$;

-- اختياري: عينات
-- insert into public.products (title, description, price, images)
-- values ('مثال 1','وصف سريع',15.00,array['https://picsum.photos/400']);