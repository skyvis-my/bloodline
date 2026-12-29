\if :{?recover_reference}
\else
\set recover_reference recover
\endif
\if :{?decline_reference}
\else
\set decline_reference decline
\endif
\if :{?retry_reference}
\else
\set retry_reference retry
\endif

-- Make selected fixture references visible inside the assertion blocks.
SELECT set_config('market.proof_recover', :'recover_reference', false) AS proof_recover \gset
SELECT set_config('market.proof_decline', :'decline_reference', false) AS proof_decline \gset
SELECT set_config('market.proof_retry', :'retry_reference', false) AS proof_retry \gset
