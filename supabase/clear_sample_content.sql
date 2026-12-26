-- One-time cleanup of the built-in demo rows from Posts, Regions & Commands,
-- and Org Chart. Run in the Supabase SQL Editor after reviewing the IDs.
BEGIN;

DELETE FROM public.posts
WHERE id::text IN ('POST-101', 'POST-102', 'POST-103', 'POST-104', 'POST-105');

DELETE FROM public.org_staff
WHERE org_node_id::text IN (
  'EXEC-DG', 'EXEC-CMD',
  'NODE-CAR', 'NODE-NCR', 'NODE-R1', 'NODE-R2', 'NODE-R3', 'NODE-R4A', 'NODE-R4B',
  'NODE-R5', 'NODE-R6', 'NODE-NIR', 'NODE-R7', 'NODE-R8', 'NODE-R9', 'NODE-R10',
  'NODE-R11', 'NODE-R12', 'NODE-R13', 'NODE-BARMM',
  'NODE-SC1', 'NODE-SC2', 'NODE-SC3', 'NODE-SC4', 'NODE-SC5', 'NODE-SC6', 'NODE-SC7',
  'NODE-SC8', 'NODE-SC9', 'NODE-SC10', 'NODE-SC11', 'NODE-SC12', 'NODE-SC13',
  'NODE-SC14', 'NODE-SC15'
);

DELETE FROM public.org_nodes
WHERE id::text IN (
  'EXEC-DG', 'EXEC-CMD',
  'NODE-CAR', 'NODE-NCR', 'NODE-R1', 'NODE-R2', 'NODE-R3', 'NODE-R4A', 'NODE-R4B',
  'NODE-R5', 'NODE-R6', 'NODE-NIR', 'NODE-R7', 'NODE-R8', 'NODE-R9', 'NODE-R10',
  'NODE-R11', 'NODE-R12', 'NODE-R13', 'NODE-BARMM',
  'NODE-SC1', 'NODE-SC2', 'NODE-SC3', 'NODE-SC4', 'NODE-SC5', 'NODE-SC6', 'NODE-SC7',
  'NODE-SC8', 'NODE-SC9', 'NODE-SC10', 'NODE-SC11', 'NODE-SC12', 'NODE-SC13',
  'NODE-SC14', 'NODE-SC15'
);

DELETE FROM public.special_commands
WHERE id::text IN ('SC1', 'SC2', 'SC3', 'SC4', 'SC5', 'SC6', 'SC7', 'SC8', 'SC9', 'SC10', 'SC11', 'SC12', 'SC13', 'SC14', 'SC15');

DELETE FROM public.regions
WHERE id::text IN ('CAR', 'NCR', 'R1', 'R2', 'R3', 'R4A', 'R4B', 'R5', 'R6', 'NIR', 'R7', 'R8', 'R9', 'R10', 'R11', 'R12', 'R13', 'BARMM');

COMMIT;
