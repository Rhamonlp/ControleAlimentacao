-- Rode UMA vez no Supabase, depois do alojamento.sql.
alter table public.alim_colaboradores add column foto text check (length(foto) <= 30000 and foto like 'data:image/jpeg;base64,%');

create function public.alim_adm_colab_foto(p_token text, p_id bigint, p_foto text) returns void language plpgsql security definer set search_path = '' as $$
begin
  perform public.alim_i_exigir(p_token);
  update public.alim_colaboradores set foto = p_foto where id = p_id;
end $$;
revoke all on function public.alim_adm_colab_foto(text, bigint, text) from public, anon, authenticated;
grant execute on function public.alim_adm_colab_foto(text, bigint, text) to anon;
