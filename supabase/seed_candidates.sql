-- PREVIEW DATA ONLY. Candidates for the presidential race, from INEC's official
-- "Final list of candidates" (Presidential and National Assembly elections, January
-- 2027), as published on inecnigeria.org (press: "Updated list of candidates for 2027
-- presidential election", PDF dated October 2026).
--
-- Names are written the way INEC lists them: surname first, in title case. INEC's list
-- also has a blank row for party "A", marked "COURT ORDER", with no named candidate; it
-- is left out here. The candidate list can still change by court order or withdrawal,
-- so check it against INEC before launch. Candidate pages are Phase 2; this lets the
-- preview show a realistic race.

do $$
declare
  v_race bigint;
begin
  select id into v_race from public.races
  where type = 'presidential' and election_date = date '2027-01-16';
  if v_race is null then
    raise exception 'Presidential race missing: run the migrations first';
  end if;
  if exists (select 1 from public.candidates where race_id = v_race) then
    raise notice 'Candidates already loaded, skipping';
    return;
  end if;

  insert into public.candidates (race_id, name, party, running_mate, disclosure_note) values
    (v_race, 'Omo-Aje Rufai Adekunle',   'Action Alliance (AA)',             'Shehu Hussaini', null),
    (v_race, 'Sowore Omoyele',           'African Action Congress (AAC)',    'Magashi Haruna Garba',
       'Omoyele Sowore is the founder of Sahara Reporters, a partner newsroom of Nigeria Wants to Know. He gets the same questions, deadline and channel as every other candidate.'),
    (v_race, 'Abubakar Atiku',           'African Democratic Congress (ADC)','Amaechi Chibuike Rotimi', null),
    (v_race, 'Abbas-Bin Aliyu',          'Action Democratic Party (ADP)',    'Ike Chinazam', null),
    (v_race, 'Tinubu Bola Ahmed',        'All Progressives Congress (APC)',  'Shettima Kashim', null),
    (v_race, 'Makinde Oluseyi Abiodun',  'Allied Peoples Movement (APM)',    'Musa Lawal Daura', null),
    (v_race, 'Yusuf Kabiru',             'Action Peoples Party (APP)',       'Ofordile Peace Egobia', null),
    (v_race, 'Adenuga Sunday',           'Boot Party (BP)',                  'Mustapha Usman Turaki', null),
    (v_race, 'Adebisi Moses Olusoji',    'Democratic Labour Alliance (DLA)', 'Abubakar Nafisat Usaku', null),
    (v_race, 'Okereke Sunday Chibuzo',   'Labour Party (LP)',                'Konto Hajja Bintu', null),
    (v_race, 'Obi Peter Gregory',        'Nigeria Democratic Congress (NDC)','Musa Mohammed Rabiu Kwankwaso', null),
    (v_race, 'Okwori Ada Elizabeth Fredrick', 'National Democratic Party (NDP)', 'Chukwuemeka Uchenna Anthony', null),
    (v_race, 'Okereke Nkem Esther',      'National Rescue Movement (NRM)',   'Sulaiman Nasir Muhammed', null),
    (v_race, 'Onor Sandy Ojang',         'Peoples Democratic Party (PDP)',   'Umaru Babangida', null),
    (v_race, 'Duke Donald',              'Peoples Redemption Party (PRP)',   'Mohammed Sule', null),
    (v_race, 'Adebayo Adewole Ebenezer', 'Social Democratic Party (SDP)',    'Bugaje Usman Muhammed', null),
    (v_race, 'Agada Peter Ada',          'Young Progressives Party (YPP)',   'Key Patience Ndidi', null),
    (v_race, 'Nwanyanwu Daniel Daberechukwu', 'Zenith Labour Party (ZLP)',   'Hassan Khalid', null);
end $$;
