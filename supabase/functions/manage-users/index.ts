import { createClient } from 'npm:@supabase/supabase-js@2';

const corsHeaders = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type',
  'Access-Control-Allow-Methods': 'POST, OPTIONS',
};

const json = (body: unknown, status = 200) => new Response(JSON.stringify(body), {
  status,
  headers: { ...corsHeaders, 'Content-Type': 'application/json' },
});

Deno.serve(async (req) => {
  if (req.method === 'OPTIONS') return new Response('ok', { headers: corsHeaders });
  if (req.method !== 'POST') return json({ error: 'Method not allowed.' }, 405);

  const authHeader = req.headers.get('Authorization');
  const token = authHeader?.replace(/^Bearer\s+/i, '');
  if (!token) return json({ error: 'Sign in with an admin account first.' }, 401);

  const supabaseUrl = Deno.env.get('SUPABASE_URL');
  const serviceRoleKey = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY');
  if (!supabaseUrl || !serviceRoleKey) return json({ error: 'User management is not configured on the server.' }, 500);

  const admin = createClient(supabaseUrl, serviceRoleKey, {
    auth: { autoRefreshToken: false, persistSession: false },
  });

  try {
    const { data: authData, error: authError } = await admin.auth.getUser(token);
    if (authError || !authData.user) return json({ error: 'Your session is invalid. Sign in again.' }, 401);

    const { data: membership, error: membershipError } = await admin
      .from('app_admins')
      .select('role')
      .eq('user_id', authData.user.id)
      .maybeSingle();
    if (membershipError) throw membershipError;
    if (membership?.role !== 'super_admin') return json({ error: 'Super Admin access is required to manage users.' }, 403);

    const payload = await req.json();

    if (payload.action === 'list') {
      const { data: usersData, error: usersError } = await admin.auth.admin.listUsers({
        page: 1,
        perPage: 1000,
      });
      if (usersError) throw usersError;

      const { data: roles, error: rolesError } = await admin
        .from('app_admins')
        .select('user_id, email, role, created_at');
      if (rolesError) throw rolesError;

      const roleById = new Map((roles || []).map((row) => [row.user_id, row]));
      const users = (usersData.users || []).map((user) => {
        const roleRow = roleById.get(user.id);
        return {
          id: user.id,
          email: user.email || '',
          name: user.user_metadata?.full_name || '',
          role: roleRow?.role || '',
          isAdmin: !!roleRow,
          confirmed: !!user.email_confirmed_at,
          createdAt: user.created_at || '',
        };
      }).sort((a, b) => b.createdAt.localeCompare(a.createdAt));

      return json({ users });
    }

    if (payload.action === 'create') {
      const email = String(payload.email || '').trim().toLowerCase();
      const password = String(payload.password || '');
      const name = String(payload.name || '').trim();
      const role = payload.role || null;
      if (!email || !password) return json({ error: 'Email and password are required.' }, 400);
      if (password.length < 8) return json({ error: 'Password must be at least 8 characters.' }, 400);
      if (role && !['editor', 'super_admin'].includes(role)) return json({ error: 'Invalid admin role.' }, 400);

      const { data: created, error: createError } = await admin.auth.admin.createUser({
        email,
        password,
        email_confirm: true,
        user_metadata: { full_name: name },
      });
      if (createError) throw createError;

      if (role) {
        const { error: roleError } = await admin.from('app_admins').upsert({
          user_id: created.user.id,
          email,
          role,
        }, { onConflict: 'user_id' });
        if (roleError) {
          await admin.auth.admin.deleteUser(created.user.id);
          throw roleError;
        }
      }

      return json({ id: created.user.id, email, confirmed: true });
    }

    if (payload.action === 'set-role') {
      const userId = String(payload.userId || '');
      const role = payload.role || null;
      if (!userId) return json({ error: 'User ID is required.' }, 400);
      if (role && !['editor', 'super_admin'].includes(role)) return json({ error: 'Invalid admin role.' }, 400);
      if (userId === authData.user.id) return json({ error: 'You cannot change your own role.' }, 400);
      if (!role) {
        const { error } = await admin.from('app_admins').delete().eq('user_id', userId);
        if (error) throw error;
      } else {
        const { data: target, error: targetError } = await admin.auth.admin.getUserById(userId);
        if (targetError) throw targetError;
        if (!target.user?.email) return json({ error: 'User email was not found.' }, 404);
        const { error } = await admin.from('app_admins').upsert({
          user_id: userId,
          email: target.user.email,
          role,
        }, { onConflict: 'user_id' });
        if (error) throw error;
      }
      return json({ success: true });
    }

    if (payload.action === 'confirm-email') {
      const userId = String(payload.userId || '');
      if (!userId) return json({ error: 'User ID is required.' }, 400);
      const { error } = await admin.auth.admin.updateUserById(userId, { email_confirm: true });
      if (error) throw error;
      return json({ success: true });
    }

    if (payload.action === 'update') {
      const userId = String(payload.userId || '');
      if (!userId) return json({ error: 'User ID is required.' }, 400);
      const changes: { password?: string; user_metadata?: { full_name: string } } = {};
      if (typeof payload.name === 'string') changes.user_metadata = { full_name: payload.name.trim() };
      if (payload.password) {
        const password = String(payload.password);
        if (password.length < 8) return json({ error: 'Password must be at least 8 characters.' }, 400);
        changes.password = password;
      }
      if (Object.keys(changes).length === 0) return json({ error: 'Nothing to update.' }, 400);
      const { error } = await admin.auth.admin.updateUserById(userId, changes);
      if (error) throw error;
      return json({ success: true });
    }

    if (payload.action === 'delete') {
      const userId = String(payload.userId || '');
      if (!userId) return json({ error: 'User ID is required.' }, 400);
      if (userId === authData.user.id) return json({ error: 'You cannot delete your own account.' }, 400);
      // app_admins rows are removed by the ON DELETE CASCADE foreign key
      const { error } = await admin.auth.admin.deleteUser(userId);
      if (error) throw error;
      return json({ success: true });
    }

    return json({ error: 'Unsupported action.' }, 400);
  } catch (error) {
    return json({ error: error instanceof Error ? error.message : 'User management failed.' }, 400);
  }
});
