# ControleAlimentacao
Sistema de tickets para controle de alimentação.

- `index.html`: o site (Vigia e ADM), publicado na Vercel.
- `banco.sql`: estrutura do banco no Supabase (tabelas e funções `alim_*`), já aplicada.

O Vigia registra a refeição e ela vai direto para o banco; o ADM vê em até 10 segundos.
Sem internet, o registro fica no aparelho e é enviado sozinho quando a conexão volta, com o site aberto.
