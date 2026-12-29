-- Rode UMA vez no Supabase, depois de alojamento.sql, fotos.sql e integracao.sql.
-- Só responde a quem tem o código do posto. Sem p_numeros: só o índice (leve). Com p_numeros: as fotos.
create function public.alim_vigia_fotos(p_codigo text, p_numeros text[] default null) returns jsonb language plpgsql stable security definer set search_path = '' as $$
begin
  if not exists (select 1 from public.alim_config where codigo_posto = upper(replace(coalesce(p_codigo, ''), ' ', ''))) then
    return jsonb_build_object('ok', false);
  end if;
  return jsonb_build_object('ok', true, 'itens', coalesce((
    select jsonb_object_agg(t.numero, jsonb_build_object('h', md5(c.foto), 'q', c.quarto) ||
      case when p_numeros is null then '{}'::jsonb else jsonb_build_object('f', c.foto) end)
    from public.alim_colaboradores c
    join public.alim_tickets t on t.numero = c.numero and lower(t.nome) = lower(c.nome) and t.apagado_em is null
    where c.apagado_em is null and c.foto is not null and (p_numeros is null or t.numero = any(p_numeros))), '{}'));
end $$;
revoke all on function public.alim_vigia_fotos(text, text[]) from public, anon, authenticated;
grant execute on function public.alim_vigia_fotos(text, text[]) to anon;
