part of '_migrations.dart';

/// Give an OAuth email login two credentials for one single-use transaction.
final m0368 = Migration('0368', [
  r'''
ALTER TABLE public.email_auth_transaction
  ADD COLUMN oauth_tx_id uuid REFERENCES public.oauth_authorize_tx(id) ON DELETE CASCADE,
  ADD COLUMN code_hash text,
  ADD COLUMN code_attempts integer NOT NULL DEFAULT 0,
  ADD CONSTRAINT email_auth_transaction_code_check CHECK (
    (oauth_tx_id IS NULL AND code_hash IS NULL AND code_attempts = 0)
    OR (oauth_tx_id IS NOT NULL AND code_hash IS NOT NULL
        AND code_hash ~ '^[0-9a-f]{64}$' AND link_account_id IS NULL
        AND code_attempts BETWEEN 0 AND 5)
  )
''',
  '''
CREATE INDEX email_auth_transaction_oauth_tx_idx
  ON public.email_auth_transaction (oauth_tx_id) WHERE oauth_tx_id IS NOT NULL
''',
]);
