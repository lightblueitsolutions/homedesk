-- Order uploads (P1-M8, DL-400): Demo Healthcare's Pharmacy delivery asks for an optional photo
-- of the prescription on one-off orders, so the job sheet shows the upload panel in previews and
-- in the browser gates. Optional, so nothing in the demo is blocked. The rows themselves are made
-- by the database when each workspace is added.
-- Standard 6.1 §14 (DL-3662): the whole file runs in one transaction; an error leaves nothing half-loaded.
begin;

update public.workspace_upload_rules
set is_on = true, is_mandatory = false, file_kind = 'photo_or_pdf', max_files = 3,
    instruction = 'Photo of the prescription, if the customer has one'
where tenant_id = 'd1000000-0000-4000-8000-000000000000'
  and workspace_id = 'd1a00000-0000-4000-8000-000000000001'
  and order_kind = 'one_off';

commit;
