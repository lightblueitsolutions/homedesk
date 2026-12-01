-- Re-sync of the Support read twins (DL-1508): offline mode (20261202700000) added Super admin read
-- rules after the Phase 4 console migration in number order, so on a fresh database their Support
-- twins must be made again here. On the hosted database this simply rebuilds the same twins.
select app.p4_mirror_support_reads();
