-- ============================================================================
-- GESMAK PROSPECT — Schéma complet Terrain, Contrats, Wave, Commissions & Pont GESMAK
-- KEVIN TECH PRO (AKOH Ago Armand Kevin)
-- ============================================================================

CREATE EXTENSION IF NOT EXISTS pgcrypto;

ALTER TABLE public.establishments ADD COLUMN IF NOT EXISTS services text[];
ALTER TABLE public.establishments ADD COLUMN IF NOT EXISTS allowed_types text[];

-- 1. Agents commerciaux & Direction KEVIN TECH PRO
CREATE TABLE IF NOT EXISTS public.prospect_agents (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id uuid NOT NULL UNIQUE,
  full_name text NOT NULL,
  phone text NOT NULL,
  whatsapp text,
  wave_phone text,
  zone_commune text DEFAULT 'Abidjan',
  role text NOT NULL DEFAULT 'commercial'
    CHECK (role IN ('commercial', 'supervisor', 'admin')),
  status text NOT NULL DEFAULT 'active'
    CHECK (status IN ('active', 'suspended', 'inactive')),
  monthly_target int NOT NULL DEFAULT 10,
  contract_accepted_at timestamptz,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS idx_prospect_agents_user ON public.prospect_agents(user_id);
CREATE INDEX IF NOT EXISTS idx_prospect_agents_role ON public.prospect_agents(role);

-- Helper : savoir si l'utilisateur connecté est Direction / Admin KTP ou Super Admin GESMAK
CREATE OR REPLACE FUNCTION public.is_prospect_admin()
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT
    EXISTS (
      SELECT 1 FROM public.members m
      WHERE m.user_id = auth.uid()
        AND m.role IN ('super_admin', 'admin')
        AND m.status = 'active'
    )
    OR EXISTS (
      SELECT 1 FROM public.prospect_agents pa
      WHERE pa.user_id = auth.uid()
        AND pa.role = 'admin'
        AND pa.status = 'active'
    );
$$;

CREATE OR REPLACE FUNCTION public.is_prospect_supervisor()
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT
    public.is_prospect_admin()
    OR EXISTS (
      SELECT 1 FROM public.prospect_agents pa
      WHERE pa.user_id = auth.uid()
        AND pa.role IN ('supervisor', 'admin')
        AND pa.status = 'active'
    );
$$;

CREATE OR REPLACE FUNCTION public.current_prospect_agent_id()
RETURNS uuid
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT id FROM public.prospect_agents WHERE user_id = auth.uid() LIMIT 1;
$$;

-- 2. Prospects & Établissements cibles
CREATE TABLE IF NOT EXISTS public.prospect_leads (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  agent_id uuid REFERENCES public.prospect_agents(id) ON DELETE SET NULL,
  created_by_agent_id uuid REFERENCES public.prospect_agents(id) ON DELETE SET NULL,
  establishment_name text NOT NULL,
  manager_name text NOT NULL,
  phone text NOT NULL,
  normalized_phone text NOT NULL,
  whatsapp text,
  commune text NOT NULL DEFAULT 'Abidjan',
  quartier text,
  landmark text,
  latitude double precision,
  longitude double precision,
  photo_url text,
  business_types text[] NOT NULL DEFAULT ARRAY['maquis']::text[],
  services_count int NOT NULL DEFAULT 1,
  current_tool text DEFAULT 'cahier',
  estimated_tables int NOT NULL DEFAULT 0,
  estimated_rooms int NOT NULL DEFAULT 0,
  interest_level text NOT NULL DEFAULT 'tiede'
    CHECK (interest_level IN ('chaud', 'tiede', 'froid')),
  status text NOT NULL DEFAULT 'a_visiter'
    CHECK (status IN ('a_visiter', 'demo_faite', 'essai_actif', 'attente_paiement', 'client_actif', 'a_relancer', 'expire')),
  trial_option text NOT NULL DEFAULT 'A'
    CHECK (trial_option IN ('A', 'B')),
  trial_starts_at timestamptz,
  trial_ends_at timestamptz,
  initial_fee_fcfa int NOT NULL DEFAULT 25000,
  monthly_fee_fcfa int NOT NULL DEFAULT 10000,
  commission_fcfa int NOT NULL DEFAULT 5000,
  loyalty_bonus_m3_fcfa int NOT NULL DEFAULT 2000,
  contract_signed_at timestamptz,
  contract_signature_b64 text,
  checklist_json jsonb NOT NULL DEFAULT '{}'::jsonb,
  linked_establishment_id uuid REFERENCES public.establishments(id) ON DELETE SET NULL,
  last_action_at timestamptz NOT NULL DEFAULT now(),
  expires_at timestamptz NOT NULL DEFAULT (now() + interval '14 days'),
  notes text,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS idx_prospect_leads_agent ON public.prospect_leads(agent_id);
CREATE INDEX IF NOT EXISTS idx_prospect_leads_status ON public.prospect_leads(status);
CREATE INDEX IF NOT EXISTS idx_prospect_leads_norm_phone ON public.prospect_leads(normalized_phone);

-- 3. Visites, Démos, Installations & Formations
CREATE TABLE IF NOT EXISTS public.prospect_visits (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  lead_id uuid NOT NULL REFERENCES public.prospect_leads(id) ON DELETE CASCADE,
  agent_id uuid NOT NULL REFERENCES public.prospect_agents(id) ON DELETE CASCADE,
  visit_type text NOT NULL DEFAULT 'prospection'
    CHECK (visit_type IN ('prospection', 'demo', 'installation', 'formation', 'suivi', 'relance')),
  outcome text NOT NULL DEFAULT 'realisee',
  notes text,
  latitude double precision,
  longitude double precision,
  participants_count int NOT NULL DEFAULT 1,
  checklist_done boolean NOT NULL DEFAULT false,
  visited_at timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS idx_prospect_visits_lead ON public.prospect_visits(lead_id);

-- 4. Paiements Wave déclarés & validés par la Direction
CREATE TABLE IF NOT EXISTS public.prospect_payments (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  lead_id uuid NOT NULL REFERENCES public.prospect_leads(id) ON DELETE CASCADE,
  agent_id uuid NOT NULL REFERENCES public.prospect_agents(id) ON DELETE CASCADE,
  payment_kind text NOT NULL DEFAULT 'activation'
    CHECK (payment_kind IN ('acompte_essai_b', 'activation', 'renouvellement', 'upsell')),
  amount_fcfa int NOT NULL CHECK (amount_fcfa > 0),
  wave_reference text NOT NULL,
  proof_url text,
  proof_note text,
  status text NOT NULL DEFAULT 'pending'
    CHECK (status IN ('pending', 'approved', 'rejected')),
  submitted_at timestamptz NOT NULL DEFAULT now(),
  decided_at timestamptz,
  decided_by uuid
);

CREATE INDEX IF NOT EXISTS idx_prospect_payments_status ON public.prospect_payments(status);
CREATE INDEX IF NOT EXISTS idx_prospect_payments_lead ON public.prospect_payments(lead_id);

-- 5. Commissions & Bonus M3
CREATE TABLE IF NOT EXISTS public.prospect_commissions (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  lead_id uuid NOT NULL REFERENCES public.prospect_leads(id) ON DELETE CASCADE,
  agent_id uuid NOT NULL REFERENCES public.prospect_agents(id) ON DELETE CASCADE,
  payment_id uuid REFERENCES public.prospect_payments(id) ON DELETE SET NULL,
  kind text NOT NULL DEFAULT 'activation'
    CHECK (kind IN ('activation', 'bonus_m3', 'upsell')),
  amount_fcfa int NOT NULL CHECK (amount_fcfa >= 0),
  status text NOT NULL DEFAULT 'pending_validation'
    CHECK (status IN ('pending_validation', 'validated_to_pay', 'paid', 'cancelled')),
  wave_payout_ref text,
  paid_at timestamptz,
  validated_by uuid,
  created_at timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS idx_prospect_commissions_agent ON public.prospect_commissions(agent_id);
CREATE INDEX IF NOT EXISTS idx_prospect_commissions_status ON public.prospect_commissions(status);

-- 6. Tickets SAV / Upsell / Formation
CREATE TABLE IF NOT EXISTS public.prospect_tickets (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  lead_id uuid NOT NULL REFERENCES public.prospect_leads(id) ON DELETE CASCADE,
  agent_id uuid NOT NULL REFERENCES public.prospect_agents(id) ON DELETE CASCADE,
  category text NOT NULL DEFAULT 'support'
    CHECK (category IN ('support', 'upsell_service', 'formation', 'materiel', 'renouvellement')),
  priority text NOT NULL DEFAULT 'normale'
    CHECK (priority IN ('basse', 'normale', 'urgente')),
  title text NOT NULL,
  description text,
  status text NOT NULL DEFAULT 'open'
    CHECK (status IN ('open', 'in_progress', 'resolved')),
  created_at timestamptz NOT NULL DEFAULT now()
);

-- 7. Journal d'audit
CREATE TABLE IF NOT EXISTS public.prospect_audit_logs (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  actor_user_id uuid,
  action text NOT NULL,
  target_type text NOT NULL,
  target_id uuid,
  details jsonb NOT NULL DEFAULT '{}'::jsonb,
  created_at timestamptz NOT NULL DEFAULT now()
);

-- ============================================================================
-- TRIGGERS DE SÉCURITÉ ANTI-FRAUDE & ANTI-DOUBLON
-- ============================================================================

CREATE OR REPLACE FUNCTION public.protect_prospect_agent_role()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  IF auth.uid() IS NULL OR public.is_prospect_admin() THEN
    NEW.updated_at := now();
    RETURN NEW;
  END IF;

  IF TG_OP = 'INSERT' THEN
    NEW.role := 'commercial';
    NEW.status := 'active';
  ELSE
    IF NEW.role IS DISTINCT FROM OLD.role OR NEW.status IS DISTINCT FROM OLD.status THEN
      RAISE EXCEPTION 'Seule la Direction KEVIN TECH PRO peut modifier le rôle ou statut.' USING ERRCODE = '42501';
    END IF;
  END IF;
  NEW.updated_at := now();
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_protect_prospect_agent_role ON public.prospect_agents;
CREATE TRIGGER trg_protect_prospect_agent_role
  BEFORE INSERT OR UPDATE ON public.prospect_agents
  FOR EACH ROW
  EXECUTE FUNCTION public.protect_prospect_agent_role();

CREATE OR REPLACE FUNCTION public.guard_prospect_lead_changes()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_existing_owner uuid;
BEGIN
  NEW.updated_at := now();
  IF TG_OP = 'INSERT' THEN
    SELECT agent_id INTO v_existing_owner
      FROM public.prospect_leads
     WHERE normalized_phone = NEW.normalized_phone
       AND status <> 'expire'
       AND agent_id IS NOT NULL
     LIMIT 1;

    IF v_existing_owner IS NOT NULL AND v_existing_owner IS DISTINCT FROM NEW.agent_id AND NOT public.is_prospect_admin() THEN
      RAISE EXCEPTION 'DOUBLON_PROSPECT: Ce numéro est déjà suivi par un autre commercial.' USING ERRCODE = 'P0001';
    END IF;

    IF NOT public.is_prospect_admin() THEN
      IF NEW.status = 'client_actif' THEN
        NEW.status := 'attente_paiement';
      END IF;
    END IF;
    RETURN NEW;
  END IF;

  IF NOT public.is_prospect_admin() THEN
    IF NEW.agent_id IS DISTINCT FROM OLD.agent_id AND OLD.agent_id IS NOT NULL THEN
      RAISE EXCEPTION 'Seule la Direction peut réattribuer un prospect.' USING ERRCODE = '42501';
    END IF;
    IF NEW.status = 'client_actif' AND OLD.status <> 'client_actif' THEN
      RAISE EXCEPTION 'Seule la Direction valide un Client Actif après vérification Wave.' USING ERRCODE = '42501';
    END IF;
  END IF;
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_guard_prospect_lead_changes ON public.prospect_leads;
CREATE TRIGGER trg_guard_prospect_lead_changes
  BEFORE INSERT OR UPDATE ON public.prospect_leads
  FOR EACH ROW
  EXECUTE FUNCTION public.guard_prospect_lead_changes();

-- ============================================================================
-- RLS POLICIES
-- ============================================================================

ALTER TABLE public.prospect_agents ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.prospect_leads ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.prospect_visits ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.prospect_payments ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.prospect_commissions ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.prospect_tickets ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.prospect_audit_logs ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS pa_select ON public.prospect_agents;
CREATE POLICY pa_select ON public.prospect_agents FOR SELECT TO authenticated
  USING (user_id = auth.uid() OR public.is_prospect_supervisor());

DROP POLICY IF EXISTS pa_insert ON public.prospect_agents;
CREATE POLICY pa_insert ON public.prospect_agents FOR INSERT TO authenticated
  WITH CHECK (user_id = auth.uid() OR public.is_prospect_admin());

DROP POLICY IF EXISTS pa_update ON public.prospect_agents;
CREATE POLICY pa_update ON public.prospect_agents FOR UPDATE TO authenticated
  USING (user_id = auth.uid() OR public.is_prospect_admin())
  WITH CHECK (user_id = auth.uid() OR public.is_prospect_admin());

DROP POLICY IF EXISTS pl_select ON public.prospect_leads;
CREATE POLICY pl_select ON public.prospect_leads FOR SELECT TO authenticated
  USING (
    public.is_prospect_supervisor()
    OR agent_id = public.current_prospect_agent_id()
    OR status = 'expire'
  );

DROP POLICY IF EXISTS pl_insert ON public.prospect_leads;
CREATE POLICY pl_insert ON public.prospect_leads FOR INSERT TO authenticated
  WITH CHECK (
    public.is_prospect_admin()
    OR agent_id = public.current_prospect_agent_id()
  );

DROP POLICY IF EXISTS pl_update ON public.prospect_leads;
CREATE POLICY pl_update ON public.prospect_leads FOR UPDATE TO authenticated
  USING (
    public.is_prospect_supervisor()
    OR agent_id = public.current_prospect_agent_id()
  )
  WITH CHECK (
    public.is_prospect_supervisor()
    OR agent_id = public.current_prospect_agent_id()
  );

DROP POLICY IF EXISTS pv_all ON public.prospect_visits;
CREATE POLICY pv_all ON public.prospect_visits FOR ALL TO authenticated
  USING (public.is_prospect_supervisor() OR agent_id = public.current_prospect_agent_id())
  WITH CHECK (public.is_prospect_supervisor() OR agent_id = public.current_prospect_agent_id());

DROP POLICY IF EXISTS pp_select ON public.prospect_payments;
CREATE POLICY pp_select ON public.prospect_payments FOR SELECT TO authenticated
  USING (public.is_prospect_supervisor() OR agent_id = public.current_prospect_agent_id());

DROP POLICY IF EXISTS pp_insert ON public.prospect_payments;
CREATE POLICY pp_insert ON public.prospect_payments FOR INSERT TO authenticated
  WITH CHECK (
    status = 'pending'
    AND (public.is_prospect_admin() OR agent_id = public.current_prospect_agent_id())
  );

DROP POLICY IF EXISTS pp_update_admin ON public.prospect_payments;
CREATE POLICY pp_update_admin ON public.prospect_payments FOR UPDATE TO authenticated
  USING (public.is_prospect_admin())
  WITH CHECK (public.is_prospect_admin());

DROP POLICY IF EXISTS pc_select ON public.prospect_commissions;
CREATE POLICY pc_select ON public.prospect_commissions FOR SELECT TO authenticated
  USING (public.is_prospect_supervisor() OR agent_id = public.current_prospect_agent_id());

DROP POLICY IF EXISTS pc_admin ON public.prospect_commissions;
CREATE POLICY pc_admin ON public.prospect_commissions FOR ALL TO authenticated
  USING (public.is_prospect_admin())
  WITH CHECK (public.is_prospect_admin());

DROP POLICY IF EXISTS pt_all ON public.prospect_tickets;
CREATE POLICY pt_all ON public.prospect_tickets FOR ALL TO authenticated
  USING (public.is_prospect_supervisor() OR agent_id = public.current_prospect_agent_id())
  WITH CHECK (public.is_prospect_supervisor() OR agent_id = public.current_prospect_agent_id());

DROP POLICY IF EXISTS pal_select ON public.prospect_audit_logs;
CREATE POLICY pal_select ON public.prospect_audit_logs FOR SELECT TO authenticated
  USING (public.is_prospect_supervisor());

DROP POLICY IF EXISTS pal_insert ON public.prospect_audit_logs;
CREATE POLICY pal_insert ON public.prospect_audit_logs FOR INSERT TO authenticated
  WITH CHECK (auth.uid() IS NOT NULL);

-- ============================================================================
-- RPC MÉTIER : EXPIRATION 14J, ACTIVATION ESSAI GESMAK, PAIEMENT & COMMISSION
-- ============================================================================

CREATE OR REPLACE FUNCTION public.release_expired_prospects()
RETURNS int
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_count int;
BEGIN
  IF NOT public.is_prospect_supervisor() THEN
    RAISE EXCEPTION 'Accès réservé à la Direction' USING ERRCODE = '42501';
  END IF;

  UPDATE public.prospect_leads
     SET status = 'expire',
         updated_at = now()
   WHERE status IN ('a_visiter', 'a_relancer')
     AND last_action_at < (now() - interval '14 days');

  GET DIAGNOSTICS v_count = ROW_COUNT;

  INSERT INTO public.prospect_audit_logs (actor_user_id, action, target_type, details)
  VALUES (auth.uid(), 'release_expired_prospects', 'prospect_leads', jsonb_build_object('released_count', v_count));

  RETURN v_count;
END;
$$;

CREATE OR REPLACE FUNCTION public.reassign_prospect_lead(
  p_lead_id uuid,
  p_new_agent_id uuid,
  p_reason text DEFAULT 'Réattribution Direction'
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_old_agent uuid;
BEGIN
  IF NOT public.is_prospect_admin() THEN
    RAISE EXCEPTION 'Seule la Direction peut réattribuer un prospect' USING ERRCODE = '42501';
  END IF;

  SELECT agent_id INTO v_old_agent FROM public.prospect_leads WHERE id = p_lead_id;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Prospect introuvable';
  END IF;

  UPDATE public.prospect_leads
     SET agent_id = p_new_agent_id,
         status = CASE WHEN status = 'expire' THEN 'a_visiter' ELSE status END,
         last_action_at = now(),
         expires_at = now() + interval '14 days',
         updated_at = now()
   WHERE id = p_lead_id;

  INSERT INTO public.prospect_audit_logs (actor_user_id, action, target_type, target_id, details)
  VALUES (
    auth.uid(),
    'reassign_prospect',
    'prospect_leads',
    p_lead_id,
    jsonb_build_object('old_agent_id', v_old_agent, 'new_agent_id', p_new_agent_id, 'reason', p_reason)
  );

  RETURN jsonb_build_object('ok', true, 'lead_id', p_lead_id, 'new_agent_id', p_new_agent_id);
END;
$$;

CREATE OR REPLACE FUNCTION public.activate_prospect_trial(p_lead_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_lead public.prospect_leads%ROWTYPE;
  v_est_id uuid;
  v_main_type text;
  v_tier text;
  v_addr text;
BEGIN
  IF NOT public.is_prospect_admin() THEN
    RAISE EXCEPTION 'Seule la Direction peut activer un essai GESMAK' USING ERRCODE = '42501';
  END IF;

  SELECT * INTO v_lead FROM public.prospect_leads WHERE id = p_lead_id FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Prospect introuvable';
  END IF;

  v_main_type := COALESCE(v_lead.business_types[1], 'maquis');
  v_addr := NULLIF(TRIM(COALESCE(v_lead.commune, '') || ' ' || COALESCE(v_lead.quartier, '')), '');
  v_tier := CASE
    WHEN v_lead.services_count >= 4 THEN 'business'
    WHEN v_lead.services_count >= 2 THEN 'pro'
    ELSE 'starter'
  END;

  IF v_lead.linked_establishment_id IS NULL THEN
    INSERT INTO public.establishments (
      name, type, phone, address, latitude, longitude, services, allowed_types,
      subscription_status, trial_ends_at, plan_tier, created_by
    ) VALUES (
      v_lead.establishment_name,
      v_main_type,
      v_lead.phone,
      v_addr,
      v_lead.latitude,
      v_lead.longitude,
      v_lead.business_types,
      v_lead.business_types,
      'trial',
      now() + interval '14 days',
      v_tier,
      auth.uid()
    )
    RETURNING id INTO v_est_id;
  ELSE
    v_est_id := v_lead.linked_establishment_id;
    UPDATE public.establishments
       SET allowed_types = v_lead.business_types,
           services = v_lead.business_types,
           subscription_status = 'trial',
           trial_ends_at = now() + interval '14 days',
           plan_tier = v_tier
     WHERE id = v_est_id;
  END IF;

  UPDATE public.prospect_leads
     SET status = 'essai_actif',
         trial_starts_at = now(),
         trial_ends_at = now() + interval '14 days',
         linked_establishment_id = v_est_id,
         last_action_at = now(),
         updated_at = now()
   WHERE id = p_lead_id;

  INSERT INTO public.prospect_audit_logs (actor_user_id, action, target_type, target_id, details)
  VALUES (auth.uid(), 'activate_trial_14d', 'prospect_leads', p_lead_id, jsonb_build_object('establishment_id', v_est_id));

  RETURN jsonb_build_object('ok', true, 'establishment_id', v_est_id);
END;
$$;

CREATE OR REPLACE FUNCTION public.approve_prospect_payment_and_activate(
  p_payment_id uuid,
  p_note text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_pay public.prospect_payments%ROWTYPE;
  v_lead public.prospect_leads%ROWTYPE;
  v_est_id uuid;
  v_main_type text;
  v_tier text;
  v_addr text;
  v_comm_amount int := 0;
BEGIN
  IF NOT public.is_prospect_admin() THEN
    RAISE EXCEPTION 'Seule la Direction peut valider un paiement Wave' USING ERRCODE = '42501';
  END IF;

  SELECT * INTO v_pay FROM public.prospect_payments WHERE id = p_payment_id FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Paiement introuvable';
  END IF;
  IF v_pay.status = 'approved' THEN
    RETURN jsonb_build_object('ok', true, 'idempotent', true);
  END IF;

  SELECT * INTO v_lead FROM public.prospect_leads WHERE id = v_pay.lead_id FOR UPDATE;

  UPDATE public.prospect_payments
     SET status = 'approved',
         decided_at = now(),
         decided_by = auth.uid(),
         proof_note = COALESCE(p_note, proof_note)
   WHERE id = p_payment_id;

  v_main_type := COALESCE(v_lead.business_types[1], 'maquis');
  v_addr := NULLIF(TRIM(COALESCE(v_lead.commune, '') || ' ' || COALESCE(v_lead.quartier, '')), '');
  v_tier := CASE
    WHEN v_lead.services_count >= 4 THEN 'business'
    WHEN v_lead.services_count >= 2 THEN 'pro'
    ELSE 'starter'
  END;

  IF v_pay.payment_kind = 'acompte_essai_b' THEN
    PERFORM public.activate_prospect_trial(v_lead.id);
    RETURN jsonb_build_object('ok', true, 'kind', 'acompte_essai_b');
  END IF;

  IF v_lead.linked_establishment_id IS NULL THEN
    INSERT INTO public.establishments (
      name, type, phone, address, latitude, longitude, services, allowed_types,
      subscription_status, subscription_ends_at, last_payment_at, plan_tier, created_by
    ) VALUES (
      v_lead.establishment_name,
      v_main_type,
      v_lead.phone,
      v_addr,
      v_lead.latitude,
      v_lead.longitude,
      v_lead.business_types,
      v_lead.business_types,
      'active',
      now() + interval '1 month',
      now(),
      v_tier,
      auth.uid()
    )
    RETURNING id INTO v_est_id;
  ELSE
    v_est_id := v_lead.linked_establishment_id;
    UPDATE public.establishments
       SET allowed_types = v_lead.business_types,
           services = v_lead.business_types,
           subscription_status = 'active',
           subscription_ends_at = GREATEST(COALESCE(subscription_ends_at, now()), now()) + interval '1 month',
           last_payment_at = now(),
           plan_tier = v_tier
     WHERE id = v_est_id;
  END IF;

  UPDATE public.prospect_leads
     SET status = 'client_actif',
         linked_establishment_id = v_est_id,
         last_action_at = now(),
         updated_at = now()
   WHERE id = v_lead.id;

  IF v_pay.payment_kind = 'activation' THEN
    v_comm_amount := v_lead.commission_fcfa;
    INSERT INTO public.prospect_commissions (lead_id, agent_id, payment_id, kind, amount_fcfa, status, validated_by)
    VALUES (v_lead.id, v_pay.agent_id, v_pay.id, 'activation', v_comm_amount, 'validated_to_pay', auth.uid());
  ELSIF v_pay.payment_kind = 'upsell' THEN
    v_comm_amount := GREATEST(v_lead.commission_fcfa - 5000, 3000);
    INSERT INTO public.prospect_commissions (lead_id, agent_id, payment_id, kind, amount_fcfa, status, validated_by)
    VALUES (v_lead.id, v_pay.agent_id, v_pay.id, 'upsell', v_comm_amount, 'validated_to_pay', auth.uid());
  END IF;

  INSERT INTO public.prospect_audit_logs (actor_user_id, action, target_type, target_id, details)
  VALUES (
    auth.uid(),
    'approve_payment_and_activate',
    'prospect_payments',
    p_payment_id,
    jsonb_build_object('lead_id', v_lead.id, 'establishment_id', v_est_id, 'commission_fcfa', v_comm_amount)
  );

  RETURN jsonb_build_object('ok', true, 'establishment_id', v_est_id, 'commission_fcfa', v_comm_amount);
END;
$$;

CREATE OR REPLACE FUNCTION public.pay_prospect_commission(
  p_commission_id uuid,
  p_wave_payout_ref text
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  IF NOT public.is_prospect_admin() THEN
    RAISE EXCEPTION 'Seule la Direction peut marquer une commission payée' USING ERRCODE = '42501';
  END IF;

  UPDATE public.prospect_commissions
     SET status = 'paid',
         wave_payout_ref = p_wave_payout_ref,
         paid_at = now(),
         validated_by = auth.uid()
   WHERE id = p_commission_id;

  INSERT INTO public.prospect_audit_logs (actor_user_id, action, target_type, target_id, details)
  VALUES (auth.uid(), 'pay_commission', 'prospect_commissions', p_commission_id, jsonb_build_object('wave_payout_ref', p_wave_payout_ref));

  RETURN jsonb_build_object('ok', true);
END;
$$;

GRANT EXECUTE ON FUNCTION public.is_prospect_admin() TO authenticated;
GRANT EXECUTE ON FUNCTION public.is_prospect_supervisor() TO authenticated;
GRANT EXECUTE ON FUNCTION public.current_prospect_agent_id() TO authenticated;
GRANT EXECUTE ON FUNCTION public.release_expired_prospects() TO authenticated;
GRANT EXECUTE ON FUNCTION public.reassign_prospect_lead(uuid, uuid, text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.activate_prospect_trial(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.approve_prospect_payment_and_activate(uuid, text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.pay_prospect_commission(uuid, text) TO authenticated;
