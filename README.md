# ControleAlimentacao
Sistema de tickets para controle de alimentação.

- `index.html`: o site (Vigia e ADM), publicado na Vercel.
- `sw.js`, `manifest.webmanifest`, `icon-*.png`: deixam o site instalável como app e abrindo sem internet.
- `banco.sql`: estrutura do banco no Supabase (tabelas e funções `alim_*`), já aplicada.

O celular do vigia baixa a lista de tickets com o código do posto (aba Tickets do ADM).
Cada refeição fica salva no celular na hora e vai sozinha para o banco quando houver internet.
