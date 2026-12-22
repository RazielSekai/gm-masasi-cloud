/* S-02 browser adapter. Requires an initialized Supabase v2 client. */
(function (root) {
  'use strict';
  const pending = new WeakMap();
  const receipts = new Map();
  async function session(db) {
    if (!pending.has(db)) pending.set(db, (async () => {
      const { data, error } = await db.auth.getSession();
      if (error) throw error;
      if (data.session) return data.session;
      const result = await db.auth.signInAnonymously();
      if (result.error) throw result.error;
      if (!result.data.session) throw new Error('Anonim oturum açılamadı.');
      return result.data.session;
    })().catch(error => { pending.delete(db); throw error; }));
    return pending.get(db);
  }
  async function call(db, name, args) {
    await session(db);
    const { data, error } = await db.rpc(name, args);
    if (error) throw new Error(error.message);
    return data;
  }
  async function route(db, name, a = {}) {
    await session(db);
    const code = a.p_room_code, invite = a.p_invite_key;
    const key = String(code || '').toUpperCase();
    switch (name) {
      case 'dnd_create_room':
        return call(db, 's02_create_room', {p_name:a.p_room_name,p_player_name:a.p_player_name});
      case 'dnd_join_room':
        return call(db, 's02_join', {p_code:code,p_invite:invite,p_name:a.p_display_name});
      case 'dnd_get_snapshot':
      case 'dnd_get_player_snapshot_v1':
        return call(db, 's02_snapshot', {p_code:code,p_invite:invite});
      case 'dnd_save_character_v4':
        return call(db, 's02_save', {p_code:code,p_invite:invite,p_character:a.p_character});
      case 'dnd_submit_chat':
        return call(db, 's02_chat', {p_code:code,p_invite:invite,p_content:a.p_content});
      case 'dnd_roll_ability_check': {
        const permit = root.prompt('Oyun yöneticisinin verdiği zar izin kimliğini girin.');
        if (!permit) throw new Error('Zar izni gerekli.');
        const roll = await call(db,'s02_roll',{p_code:code,p_permit:permit,p_ability:a.p_ability});
        if (roll.result.ability !== a.p_ability) throw new Error('İzin farklı bir yetenek için düzenlenmiş.');
        receipts.set(key, roll);
        return {...roll.result, roll:roll.result.natural};
      }
      case 'dnd_submit_action': {
        const roll = receipts.get(key);
        if (!roll) throw new Error('Önce bu hamle için yetkili zar atılmalı.');
        const result = await call(db,'s02_submit',{p_code:code,p_invite:invite,
          p_action:roll.action_id,p_receipt:roll.receipt_id,p_content:a.p_content});
        receipts.delete(key);
        return result;
      }
      case 'dnd_roll_dice':
        throw new Error('Mekanik zar için oyun yöneticisinden izin alın.');
      default:
        return call(db, name, a);
    }
  }
  root.GmS02 = { session, call, route };
})(globalThis);

