-- ============================================================================
--  FLAG CHECKLIST  —  which flags each student attempted in a date range,
--  and one student's full CTF detail.
--
--  ctf_t_flag_checklist(p_class, p_since, p_until)
--    Powers teacher.html → PROGRESS → Flag checklist (student × flag grid).
--    One row per (student, flag key) where the student either
--      - submitted at least one guess in [p_since, p_until)  (attempt_events), or
--      - has captured the flag at any time                   (flag_events).
--    p_since / p_until may be null (no limit on that side). The page decides
--    which captures fall in the range and shows earlier ones dimmed.
--
--  ctf_t_student_flags(p_student)
--    Powers the CTF details button in a student's record: every flag key the
--    student ever submitted on or captured, all time.
--
--  Both return, per flag key:
--    tries        submissions in the range (right + wrong)
--    wrongs       wrong submissions in the range
--    first_at     first submission in the range
--    last_at      latest submission in the range
--    captured_at  when the flag was captured (any time), or null
--
--  Requires attempt-log.sql. Run AFTER it. Safe to re-run.
-- ============================================================================

create index if not exists attempt_events_student_time_idx
  on attempt_events (student_id, created_at desc);

-- older 2-argument version (41.0) — replaced by the 3-argument one below
drop function if exists ctf_t_flag_checklist(uuid, timestamptz);

create or replace function ctf_t_flag_checklist(p_class uuid, p_since timestamptz, p_until timestamptz default null)
returns json language plpgsql security definer set search_path = public as $$
declare v_has boolean;
begin
  if not _is_teacher() then return json_build_object('error','not_teacher'); end if;

  select exists (
    select 1 from information_schema.tables
    where table_schema = 'public' and table_name = 'attempt_events'
  ) into v_has;
  if not v_has then return json_build_object('error','no_attempt_log'); end if;

  return coalesce((
    select json_agg(row_to_json(t)) from (
      with kids as (
        select id from students where class_id = p_class
      ),
      tried as (
        select a.student_id, a.flag_key,
               count(*)::int                               as tries,
               (count(*) filter (where not a.correct))::int as wrongs,
               min(a.created_at)                           as first_at,
               max(a.created_at)                           as last_at
        from attempt_events a
        join kids k on k.id = a.student_id
        where a.created_at >= coalesce(p_since, '-infinity'::timestamptz)
          and a.created_at <  coalesce(p_until, 'infinity'::timestamptz)
        group by a.student_id, a.flag_key
      ),
      caps as (
        select f.student_id, f.flag_key, min(f.created_at) as captured_at
        from flag_events f
        join kids k on k.id = f.student_id
        group by f.student_id, f.flag_key
      )
      select coalesce(tr.student_id, c.student_id) as student_id,
             coalesce(tr.flag_key,   c.flag_key)   as flag_key,
             coalesce(tr.tries, 0)                 as tries,
             coalesce(tr.wrongs, 0)                as wrongs,
             tr.first_at, tr.last_at,
             c.captured_at
      from tried tr
      full outer join caps c
        on c.student_id = tr.student_id and c.flag_key = tr.flag_key
    ) t
  ), '[]'::json);
end $$;
revoke all on function ctf_t_flag_checklist(uuid, timestamptz, timestamptz) from public, anon;
grant execute on function ctf_t_flag_checklist(uuid, timestamptz, timestamptz) to authenticated;

create or replace function ctf_t_student_flags(p_student uuid)
returns json language plpgsql security definer set search_path = public as $$
declare v_has boolean;
begin
  if not _is_teacher() then return json_build_object('error','not_teacher'); end if;

  select exists (
    select 1 from information_schema.tables
    where table_schema = 'public' and table_name = 'attempt_events'
  ) into v_has;
  if not v_has then return json_build_object('error','no_attempt_log'); end if;

  return coalesce((
    select json_agg(row_to_json(t)) from (
      with tried as (
        select a.flag_key,
               count(*)::int                               as tries,
               (count(*) filter (where not a.correct))::int as wrongs,
               min(a.created_at)                           as first_at,
               max(a.created_at)                           as last_at
        from attempt_events a
        where a.student_id = p_student
        group by a.flag_key
      ),
      caps as (
        select f.flag_key, min(f.created_at) as captured_at
        from flag_events f
        where f.student_id = p_student
        group by f.flag_key
      )
      select coalesce(tr.flag_key, c.flag_key) as flag_key,
             coalesce(tr.tries, 0)             as tries,
             coalesce(tr.wrongs, 0)            as wrongs,
             tr.first_at, tr.last_at,
             c.captured_at
      from tried tr
      full outer join caps c on c.flag_key = tr.flag_key
    ) t
  ), '[]'::json);
end $$;
revoke all on function ctf_t_student_flags(uuid) from public, anon;
grant execute on function ctf_t_student_flags(uuid) to authenticated;

notify pgrst, 'reload schema';
