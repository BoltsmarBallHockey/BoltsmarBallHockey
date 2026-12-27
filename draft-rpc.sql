-- Apply this additive migration in the Supabase SQL Editor after the existing
-- Boltsmar tournament migration. It does not recreate or replace existing data.
-- Draft picks are writable only through the authenticated RPCs below.
-- Canonical checked-in app path: artifacts/boltsmar-hockey-tournament/supabase/draft-rpc.sql.

begin;

alter table public.tournament_settings
  add column if not exists draft_history jsonb not null default '[]'::jsonb;

create unique index if not exists draft_picks_pick_number_unique
  on public.draft_picks (pick_number);
create unique index if not exists draft_picks_player_unique
  on public.draft_picks (player_id);

-- Prevent clients from bypassing the transactional pick validation.
revoke insert, update, delete, truncate on public.draft_picks from public, anon, authenticated;

create or replace function public.make_draft_pick(p_player_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_settings public.tournament_settings%rowtype;
  v_pick_number integer;
  v_round_index integer;
  v_round_slot integer;
  v_draft_position integer;
  v_team_id uuid;
  v_is_captain boolean;
  v_active_pick_count integer;
  v_lowest_pick_number integer;
  v_highest_pick_number integer;
  v_matching_teams integer;
  v_pick public.draft_picks%rowtype;
begin
  if coalesce(auth.jwt() -> 'app_metadata' ->> 'role', '') is distinct from 'admin' then
    raise exception 'Administrator access required' using errcode = '42501';
  end if;

  select * into v_settings
  from public.tournament_settings
  limit 1
  for update;

  if not found or not v_settings.draft_started or v_settings.draft_paused then
    raise exception 'The draft is not active';
  end if;

  if v_settings.total_teams is distinct from 8
    or v_settings.picks_per_team is distinct from 10 then
    raise exception 'Tournament must be configured for 8 teams and 10 picks per team';
  end if;

  select pg_catalog.count(*), coalesce(pg_catalog.min(pick_number), 0),
    coalesce(pg_catalog.max(pick_number), 0)
  into v_active_pick_count, v_lowest_pick_number, v_highest_pick_number
  from public.draft_picks;
  if v_active_pick_count is distinct from v_highest_pick_number
    or (v_active_pick_count > 0 and v_lowest_pick_number is distinct from 1) then
    raise exception 'Existing picks are not contiguous; reconcile the board before continuing';
  end if;
  v_pick_number := v_active_pick_count + 1;

  if v_pick_number not between 1 and v_settings.total_teams * v_settings.picks_per_team then
    raise exception 'All draft picks are already complete';
  end if;

  select is_captain into v_is_captain
  from public.players
  where id = p_player_id;
  if not found then
    raise exception 'Player not found';
  end if;
  if v_is_captain then
    raise exception 'Captains are assigned to teams and cannot be drafted';
  end if;

  v_round_index := (v_pick_number - 1) / v_settings.total_teams;
  v_round_slot := pg_catalog.mod(v_pick_number - 1, v_settings.total_teams);
  v_draft_position := case
    when pg_catalog.mod(v_round_index, 2) = 0 then v_round_slot + 1
    else v_settings.total_teams - v_round_slot
  end;

  select pg_catalog.count(*) into v_matching_teams
  from public.teams
  where draft_position = v_draft_position;
  if v_matching_teams is distinct from 1 then
    raise exception 'Each draft position must match exactly one team';
  end if;

  select id into v_team_id
  from public.teams
  where draft_position = v_draft_position;

  if (
    select pg_catalog.count(*) from public.draft_picks where team_id = v_team_id
  ) not between 0 and v_settings.picks_per_team - 1 then
    raise exception 'This team already has all of its picks';
  end if;
  if exists (select 1 from public.draft_picks where player_id = p_player_id) then
    raise exception 'This player has already been drafted';
  end if;

  insert into public.draft_picks (pick_number, player_id, team_id, picked_at)
  values (v_pick_number, p_player_id, v_team_id, pg_catalog.now())
  returning * into v_pick;

  update public.tournament_settings
  set draft_history = coalesce(draft_history, '[]'::jsonb) || pg_catalog.jsonb_build_array(
    pg_catalog.jsonb_build_object(
      'id', pg_catalog.gen_random_uuid(),
      'event_type', 'picked',
      'pick_id', v_pick.id,
      'pick_number', v_pick.pick_number,
      'player_id', v_pick.player_id,
      'team_id', v_pick.team_id,
      'actor_id', auth.uid(),
      'created_at', pg_catalog.now()
    )
  ),
  updated_at = pg_catalog.now()
  where id = v_settings.id;

  return pg_catalog.to_jsonb(v_pick);
end;
$$;

create or replace function public.set_draft_status(p_status text)
returns text
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_settings public.tournament_settings%rowtype;
  v_team_count integer;
  v_unique_positions integer;
  v_positions_in_range integer;
  v_assigned_captains integer;
  v_unique_captains integer;
  v_valid_captains integer;
  v_player_count integer;
  v_captain_players integer;
  v_draftable_players integer;
  v_active_picks integer;
begin
  if coalesce(auth.jwt() -> 'app_metadata' ->> 'role', '') is distinct from 'admin' then
    raise exception 'Administrator access required' using errcode = '42501';
  end if;
  if p_status is null or p_status not in ('in_progress', 'drafting', 'paused') then
    raise exception 'Status must be in_progress or paused';
  end if;

  select * into v_settings
  from public.tournament_settings
  limit 1
  for update;
  if not found then
    raise exception 'Tournament settings are missing';
  end if;

  select pg_catalog.count(*) into v_active_picks from public.draft_picks;

  if p_status in ('in_progress', 'drafting') then
    if v_settings.total_teams is distinct from 8
      or v_settings.picks_per_team is distinct from 10 then
      raise exception 'Tournament must be configured for 8 teams and 10 picks per team';
    end if;
    if v_active_picks not between 0
      and v_settings.total_teams * v_settings.picks_per_team - 1 then
      raise exception 'The draft is already complete';
    end if;

    if not v_settings.draft_started then
      if v_active_picks is distinct from 0 then
        raise exception 'Reset inconsistent picks before starting a new draft';
      end if;

      select pg_catalog.count(*), pg_catalog.count(distinct draft_position),
        pg_catalog.count(*) filter (where draft_position between 1 and 8),
        pg_catalog.count(captain_name),
        pg_catalog.count(distinct pg_catalog.lower(pg_catalog.btrim(captain_name)))
        into v_team_count, v_unique_positions, v_positions_in_range,
          v_assigned_captains, v_unique_captains
      from public.teams;

      select pg_catalog.count(*) into v_valid_captains
      from public.teams t
      where (
        select pg_catalog.count(*)
        from public.players p
        where pg_catalog.lower(pg_catalog.btrim(p.name))
          = pg_catalog.lower(pg_catalog.btrim(t.captain_name))
          and p.is_captain = true
      ) = 1;

      select pg_catalog.count(*), pg_catalog.count(*) filter (where is_captain),
        pg_catalog.count(*) filter (where not is_captain)
        into v_player_count, v_captain_players, v_draftable_players
      from public.players;

      if v_team_count is distinct from 8
        or v_unique_positions is distinct from 8
        or v_positions_in_range is distinct from 8
        or v_assigned_captains is distinct from v_settings.total_teams
        or v_unique_captains is distinct from v_settings.total_teams
        or v_valid_captains is distinct from v_settings.total_teams then
        raise exception 'Configure exactly eight teams in seats 1–8 and assign one unique captain to each';
      end if;
      if v_captain_players is distinct from 8 then
        raise exception 'Add exactly one captain player for every team';
      end if;
      if v_player_count is distinct from 88 then
        raise exception 'Add exactly 88 players: 8 captains and 80 draftable players';
      end if;
      if v_draftable_players is distinct from 80 then
        raise exception 'Add exactly 80 non-captain players before starting';
      end if;
    end if;

    update public.tournament_settings
    set draft_started = true, draft_paused = false, updated_at = pg_catalog.now()
    where id = v_settings.id;
    return p_status;
  end if;

  if not v_settings.draft_started then
    raise exception 'The draft has not started';
  end if;

  update public.tournament_settings
  set draft_paused = true, updated_at = pg_catalog.now()
  where id = v_settings.id;
  return 'paused';
end;
$$;

create or replace function public.undo_last_draft_pick()
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_settings public.tournament_settings%rowtype;
  v_pick public.draft_picks%rowtype;
begin
  if coalesce(auth.jwt() -> 'app_metadata' ->> 'role', '') is distinct from 'admin' then
    raise exception 'Administrator access required' using errcode = '42501';
  end if;

  select * into v_settings
  from public.tournament_settings
  limit 1
  for update;
  if not found or not v_settings.draft_started then
    raise exception 'The draft has not started';
  end if;

  select * into v_pick
  from public.draft_picks
  order by pick_number desc, picked_at desc
  limit 1
  for update;
  if not found then
    raise exception 'There are no picks to undo';
  end if;

  delete from public.draft_picks where id = v_pick.id;

  update public.tournament_settings
  set draft_paused = true,
      draft_history = coalesce(draft_history, '[]'::jsonb) || pg_catalog.jsonb_build_array(
        pg_catalog.jsonb_build_object(
          'id', pg_catalog.gen_random_uuid(),
          'event_type', 'undone',
          'pick_id', v_pick.id,
          'pick_number', v_pick.pick_number,
          'player_id', v_pick.player_id,
          'team_id', v_pick.team_id,
          'actor_id', auth.uid(),
          'created_at', pg_catalog.now()
        )
      ),
      updated_at = pg_catalog.now()
  where id = v_settings.id;

  return pg_catalog.to_jsonb(v_pick);
end;
$$;

create or replace function public.reset_draft()
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_settings public.tournament_settings%rowtype;
  v_reset_count integer;
  v_undo_events jsonb;
begin
  if coalesce(auth.jwt() -> 'app_metadata' ->> 'role', '') is distinct from 'admin' then
    raise exception 'Administrator access required' using errcode = '42501';
  end if;

  select * into v_settings
  from public.tournament_settings
  limit 1
  for update;
  if not found then
    raise exception 'Tournament settings are missing';
  end if;

  select pg_catalog.count(*) into v_reset_count from public.draft_picks;
  select coalesce(pg_catalog.jsonb_agg(
    pg_catalog.jsonb_build_object(
      'id', pg_catalog.gen_random_uuid(),
      'event_type', 'undone',
      'pick_id', id,
      'pick_number', pick_number,
      'player_id', player_id,
      'team_id', team_id,
      'actor_id', auth.uid(),
      'created_at', pg_catalog.now()
    )
    order by pick_number
  ), '[]'::jsonb)
  into v_undo_events
  from public.draft_picks;
  delete from public.draft_picks;

  update public.tournament_settings
  set draft_started = false,
      draft_paused = false,
      draft_history = coalesce(draft_history, '[]'::jsonb) || v_undo_events || pg_catalog.jsonb_build_array(
        pg_catalog.jsonb_build_object(
          'id', pg_catalog.gen_random_uuid(),
          'event_type', 'reset',
          'actor_id', auth.uid(),
          'created_at', pg_catalog.now()
        )
      ),
      updated_at = pg_catalog.now()
  where id = v_settings.id;
  return v_reset_count;
end;
$$;

revoke all on function public.make_draft_pick(uuid) from public, anon, authenticated;
revoke all on function public.set_draft_status(text) from public, anon, authenticated;
revoke all on function public.undo_last_draft_pick() from public, anon, authenticated;
revoke all on function public.reset_draft() from public, anon, authenticated;
grant execute on function public.make_draft_pick(uuid) to authenticated;
grant execute on function public.set_draft_status(text) to authenticated;
grant execute on function public.undo_last_draft_pick() to authenticated;
grant execute on function public.reset_draft() to authenticated;

commit;
