-- PREVIEW DATA. Ballot order (INEC final list serial number), incumbent flag, short bios
-- drafted from public sources for the team to edit, topics, and sample single-candidate
-- questions. Published only on the internal preview.
update public.candidates c set ballot_order = v.n, is_incumbent = v.inc, bio = v.bio, bio_source_url = v.src
from (values
  ('Omo-Aje Rufai Adekunle', 2, false, null, null),
  ('Sowore Omoyele', 3, false, 'Journalist and activist; founder of Sahara Reporters. Ran for president in 2019 and 2023 on the African Action Congress ticket.', 'https://en.wikipedia.org/wiki/Omoyele_Sowore'),
  ('Abubakar Atiku', 4, false, 'Vice President of Nigeria from 1999 to 2007. Previously ran for president in 2007, 2019 and 2023.', 'https://en.wikipedia.org/wiki/Atiku_Abubakar'),
  ('Abbas-Bin Aliyu', 5, false, null, null),
  ('Tinubu Bola Ahmed', 6, true, 'President of Nigeria since May 2023. Governor of Lagos State from 1999 to 2007.', 'https://en.wikipedia.org/wiki/Bola_Tinubu'),
  ('Makinde Oluseyi Abiodun', 7, false, 'Governor of Oyo State since 2019. Engineer and businessman.', 'https://en.wikipedia.org/wiki/Seyi_Makinde'),
  ('Yusuf Kabiru', 8, false, null, null),
  ('Adenuga Sunday', 9, false, null, null),
  ('Adebisi Moses Olusoji', 10, false, null, null),
  ('Okereke Sunday Chibuzo', 11, false, null, null),
  ('Obi Peter Gregory', 12, false, 'Governor of Anambra State from 2006 to 2014. Presidential candidate of the Labour Party in 2023.', 'https://en.wikipedia.org/wiki/Peter_Obi'),
  ('Okwori Ada Elizabeth Fredrick', 13, false, null, null),
  ('Okereke Nkem Esther', 14, false, null, null),
  ('Onor Sandy Ojang', 15, false, 'Former senator for Cross River Central.', 'https://en.wikipedia.org/wiki/Sandy_Onor'),
  ('Duke Donald', 16, false, 'Governor of Cross River State from 1999 to 2007.', 'https://en.wikipedia.org/wiki/Donald_Duke'),
  ('Adebayo Adewole Ebenezer', 17, false, 'Lawyer and founder of KAFTAN TV. Social Democratic Party presidential candidate in 2023.', 'https://en.wikipedia.org/wiki/Adewole_Adebayo'),
  ('Agada Peter Ada', 18, false, null, null),
  ('Nwanyanwu Daniel Daberechukwu', 19, false, null, null)
) as v(name, n, inc, bio, src)
where c.name = v.name;

update public.questions set topic = v.topic from (values
  ('electricity', 'Power'), ('price of food', 'Food prices'), ('kidnapping', 'Security'),
  ('light dey', 'Power'), ('jobs', 'Jobs'), ('ASUU', 'Education'), ('fuel', 'Fuel'),
  ('healthcare', 'Health'), ('farm', 'Security'), ('naira', 'Economy'), ('police', 'Policing'),
  ('state police', 'Policing'), ('roads', 'Roads'), ('pikin', 'Education'), ('minimum wage', 'Wages'),
  ('budget', 'Transparency'), ('flooding', 'Environment'), ('internet', 'Internet'), ('water', 'Water'),
  ('governance', 'Governance'), ('oil theft', 'Oil'), ('japa', 'Health'), ('read by', 'Education'),
  ('debates', 'Debates'), ('gender-based', 'Women'), ('small businesses', 'Business'),
  ('rent', 'Housing'), ('pensions', 'Pensions'), ('refineries', 'Fuel'), ('herders', 'Security'),
  ('asset declaration', 'Transparency')) as v(k, topic)
where questions.topic is null and questions.text ilike '%' || v.k || '%';

-- Sample questions aimed at one candidate (shown below the shared questions).
insert into public.questions (race_id, text, original_text, status, published_at, topic, target_candidate_id, backing_count)
select c.race_id, v.t, v.t, 'published', now() - interval '1 day', v.topic, c.id, v.n
from public.candidates c join (values
  ('Tinubu Bola Ahmed', 'Your 2023 manifesto promised 24-hour electricity in four years. Where are we now, and what changes in a second term?', 'Power', 2140),
  ('Tinubu Bola Ahmed', 'What did removing the fuel subsidy save, and where has that money gone?', 'Fuel', 1630),
  ('Abubakar Atiku', 'You promised to sell parts of NNPC. Which parts, and how will Nigerians benefit?', 'Oil', 980),
  ('Obi Peter Gregory', 'How will you move Nigeria from consumption to production in your first two years?', 'Economy', 870),
  ('Sowore Omoyele', 'How will you keep your newspaper and your government separate if you win?', 'Media', 410)
) as v(name, t, topic, n) on c.name = v.name
where not exists (select 1 from public.questions q where q.target_candidate_id = c.id);
