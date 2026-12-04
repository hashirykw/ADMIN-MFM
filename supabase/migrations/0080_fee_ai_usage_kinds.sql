-- 0080 · the fee-slip AI writes its costs as kind 'fee_gate' (the quick photo check) and 'fee_slip' (the careful batch),
-- so they count inside Sir's AI total but show on their own line
alter table public.ai_usage drop constraint if exists ai_usage_kind_check;
alter table public.ai_usage add constraint ai_usage_kind_check check (kind in ('check', 'recheck', 'learn', 'calibrate', 'fee_gate', 'fee_slip'));
