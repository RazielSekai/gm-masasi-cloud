'use strict';

// rpc is the existing Supabase client RPC function, returning { data, error }.
// The caller retains event IDs across retries. No client supplies dice values.
function createDeathBridge(rpc, code) {
  async function call(name, args) {
    const { data, error } = await rpc(name, { p_code: code, ...args });
    if (error) throw new Error(error.message || 'Ölüm sistemi isteği başarısız.');
    return data;
  }
  const status = () => call('death2014_status', {});
  const gmStatus = (key, member) => call('death2014_gm_status', { p_gm_key: key, p_member: member });
  const enroll = (key, member) => call('death2014_enroll', { p_gm_key: key, p_member: member });
  async function onTurn(combat, member) {
    if (!combat?.active || String(combat.currentActorId) !== String(member) || !combat.turnId) return null;
    const current = await status();
    if (!current) return null;
    return call('death2014_turn_result', { p_turn: String(combat.turnId) });
  }
  function gmEvent(key, member, eventId, revision, kind, options = {}) {
    return call('death2014_gm_event', {
      p_gm_key: key, p_member: member, p_event: eventId, p_revision: revision, p_kind: kind,
      p_amount: options.amount ?? null, p_critical: options.critical ?? false,
      p_receipt: options.receipt ?? null
    });
  }
  function authorizeMedicine(key, healer, target, actionId, mode = 'normal') {
    return call('s02_authorize', { p_gm_key: key, p_member: healer, p_action: actionId,
      p_content: 'death2014:medicine:' + target, p_ability: 'wis', p_skill: 'medicine', p_mode: mode });
  }
  function rollMedicine(permit, target) {
    return call('s02_roll_v2', { p_permit: permit, p_content: 'death2014:medicine:' + target });
  }
  return { status, gmStatus, enroll, onTurn, gmEvent, authorizeMedicine, rollMedicine };
}
module.exports = { createDeathBridge };
