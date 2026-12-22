// Supabase Edge Function: notify-subscribers
// Purpose: Admin-only endpoint triggered when publishing a new post or issuance.
//          Verifies caller JWT AND checks membership in public.app_admins, then
//          sends individual emails (never exposing subscriber addresses to each other)
//          with per-recipient RA 10173 one-click unsubscribe links.

import { createClient } from 'https://esm.sh/@supabase/supabase-js@2';

function buildCorsHeaders(req: Request): Record<string, string> {
  const configuredOrigin = Deno.env.get('ALLOWED_ORIGIN') || '*';
  const reqOrigin = req.headers.get('origin') || '';
  const allowOrigin =
    configuredOrigin === '*'
      ? '*'
      : configuredOrigin
          .split(',')
          .map((s) => s.trim())
          .includes(reqOrigin)
      ? reqOrigin
      : configuredOrigin.split(',')[0].trim();

  return {
    'Access-Control-Allow-Origin': allowOrigin,
    'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type',
    'Access-Control-Allow-Methods': 'POST, OPTIONS',
  };
}

function escapeHtml(str: string): string {
  return String(str ?? '')
    .replace(/&/g, '&amp;')
    .replace(/</g, '&lt;')
    .replace(/>/g, '&gt;')
    .replace(/"/g, '&quot;')
    .replace(/'/g, '&#39;');
}

function jsonResponse(
  body: Record<string, unknown>,
  status: number,
  corsHeaders: Record<string, string>,
): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...corsHeaders, 'Content-Type': 'application/json' },
  });
}

async function sendSingleAlert(opts: {
  provider: 'resend' | 'brevo';
  apiKey: string;
  fromAddress: string;
  recipient: string;
  subject: string;
  textContent: string;
  htmlContent: string;
  unsubscribeUrl: string;
}): Promise<boolean> {
  try {
    if (opts.provider === 'resend') {
      const res = await fetch('https://api.resend.com/emails', {
        method: 'POST',
        headers: {
          Authorization: `Bearer ${opts.apiKey}`,
          'Content-Type': 'application/json',
        },
        body: JSON.stringify({
          from: opts.fromAddress,
          to: [opts.recipient],
          subject: opts.subject,
          text: opts.textContent,
          html: opts.htmlContent,
          headers: {
            'List-Unsubscribe': `<${opts.unsubscribeUrl}>`,
          },
        }),
      });
      return res.ok;
    }

    const senderMatch = opts.fromAddress.match(/^(.*)<([^>]+)>$/);
    const senderName = senderMatch ? senderMatch[1].trim() : 'CCTF Philippines Portal';
    const senderEmail = senderMatch ? senderMatch[2].trim() : opts.fromAddress.trim();

    const res = await fetch('https://api.brevo.com/v3/smtp/email', {
      method: 'POST',
      headers: {
        'api-key': opts.apiKey,
        'Content-Type': 'application/json',
      },
      body: JSON.stringify({
        sender: { name: senderName, email: senderEmail },
        to: [{ email: opts.recipient }],
        subject: opts.subject,
        textContent: opts.textContent,
        htmlContent: opts.htmlContent,
        headers: {
          'List-Unsubscribe': `<${opts.unsubscribeUrl}>`,
        },
      }),
    });
    return res.ok;
  } catch {
    return false;
  }
}

Deno.serve(async (req: Request): Promise<Response> => {
  const corsHeaders = buildCorsHeaders(req);

  if (req.method === 'OPTIONS') {
    return new Response(null, { status: 204, headers: corsHeaders });
  }
  if (req.method !== 'POST') {
    return jsonResponse({ ok: false, error: 'Method not allowed.' }, 405, corsHeaders);
  }

  try {
    const supabaseUrl = Deno.env.get('SUPABASE_URL') || '';
    const anonKey = Deno.env.get('SUPABASE_ANON_KEY') || '';
    const serviceRoleKey = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY') || '';
    const authHeader = req.headers.get('authorization') || '';

    if (!supabaseUrl || !anonKey || !serviceRoleKey) {
      return jsonResponse({ ok: false, error: 'Server missing Supabase keys.' }, 500, corsHeaders);
    }
    if (!authHeader.toLowerCase().startsWith('bearer ')) {
      return jsonResponse({ ok: false, error: 'Unauthorized: missing Bearer token.' }, 401, corsHeaders);
    }

    // 1. Verify authenticated user token
    const userClient = createClient(supabaseUrl, anonKey, {
      global: { headers: { Authorization: authHeader } },
      auth: { persistSession: false, autoRefreshToken: false },
    });
    const { data: userData, error: userErr } = await userClient.auth.getUser();
    if (userErr || !userData?.user) {
      return jsonResponse({ ok: false, error: 'Unauthorized: invalid session.' }, 401, corsHeaders);
    }

    // 2. Verify membership in public.app_admins
    const adminClient = createClient(supabaseUrl, serviceRoleKey, {
      auth: { persistSession: false, autoRefreshToken: false },
    });
    const { data: adminRow } = await adminClient
      .from('app_admins')
      .select('user_id, role')
      .eq('user_id', userData.user.id)
      .maybeSingle();

    if (!adminRow) {
      return jsonResponse({ ok: false, error: 'Forbidden: admin access required.' }, 403, corsHeaders);
    }

    const body = await req.json().catch(() => null);
    if (!body || typeof body !== 'object') {
      return jsonResponse({ ok: false, error: 'Invalid JSON payload.' }, 400, corsHeaders);
    }

    const title = String(body.title || '').trim();
    const summary = String(body.summary || '').trim();
    const categoryLabel = String(body.categoryLabel || 'Official Update').trim();
    const siteUrl = Deno.env.get('SITE_PUBLIC_URL') || '';
    const safeLink = /^https?:\/\//i.test(String(body.url || ''))
      ? String(body.url)
      : /^https?:\/\//i.test(siteUrl)
      ? siteUrl
      : '';

    if (!title) {
      return jsonResponse({ ok: false, error: 'Alert title is required.' }, 400, corsHeaders);
    }

    const resendKey = Deno.env.get('RESEND_API_KEY') || '';
    const brevoKey = Deno.env.get('BREVO_API_KEY') || '';
    const fromAddress = Deno.env.get('EMAIL_FROM') || 'CCTF Philippines Portal <alerts@example.org>';

    const { data: subs, error: subsErr } = await adminClient
      .from('subscribers')
      .select('email, unsubscribe_token')
      .eq('status', 'active');

    if (subsErr) {
      return jsonResponse({ ok: false, error: 'Could not query active subscribers.' }, 500, corsHeaders);
    }

    const activeSubs = subs || [];
    if (!resendKey && !brevoKey) {
      return jsonResponse(
        {
          ok: true,
          sent: 0,
          failed: 0,
          total: activeSubs.length,
          provider: 'none',
          message: 'No email API key configured yet; alert broadcast skipped.',
        },
        200,
        corsHeaders,
      );
    }

    const provider: 'resend' | 'brevo' = resendKey ? 'resend' : 'brevo';
    const apiKey = resendKey || brevoKey;
    const subject = `[CCTF ${categoryLabel}] ${title}`;

    let sent = 0;
    let failed = 0;
    const batchSize = 10;

    for (let i = 0; i < activeSubs.length; i += batchSize) {
      const batch = activeSubs.slice(i, i + batchSize);
      const results = await Promise.all(
        batch.map((sub) => {
          const unsubscribeUrl = `${supabaseUrl}/functions/v1/manage-subscribers?token=${encodeURIComponent(
            sub.unsubscribe_token,
          )}`;
          const textContent = [
            `CCTF Philippines — ${categoryLabel}`,
            '',
            title,
            '',
            summary,
            safeLink ? `\nRead more: ${safeLink}` : '',
            '',
            `Unsubscribe: ${unsubscribeUrl}`,
          ]
            .filter((line, idx, arr) => !(line === '' && arr[idx - 1] === ''))
            .join('\n');

          const htmlContent = `
            <div style="font-family: Inter, Arial, sans-serif; max-width: 600px; margin: 0 auto; border: 1px solid #DFC27D; border-radius: 12px; overflow: hidden;">
              <div style="background: #01665E; color: #FFFFFF; padding: 18px 24px;">
                <div style="font-size: 11px; font-weight: 700; text-transform: uppercase; letter-spacing: 0.08em; opacity: 0.85;">${escapeHtml(categoryLabel)}</div>
                <h2 style="margin: 6px 0 0; font-size: 19px; line-height: 1.3;">${escapeHtml(title)}</h2>
              </div>
              <div style="padding: 20px 24px; color: #1f2937; font-size: 14px; line-height: 1.6;">
                <p style="margin-top: 0;">${escapeHtml(summary)}</p>
                ${
                  safeLink
                    ? `<p><a href="${escapeHtml(safeLink)}" style="display:inline-block; padding:10px 18px; border-radius:8px; background:#2D6A4F; color:#FFFFFF; text-decoration:none; font-size:13px; font-weight:700;">View on Official Portal &rarr;</a></p>`
                    : ''
                }
                <hr style="border: 0; border-top: 1px solid #e2e8f0; margin: 20px 0;" />
                <p style="font-size: 11px; color: #64748b; margin: 0;">You received this official alert from CCTF Philippines. <a href="${escapeHtml(unsubscribeUrl)}" style="color: #01665E;">Unsubscribe in one click</a>.</p>
              </div>
            </div>
          `;

          return sendSingleAlert({
            provider,
            apiKey,
            fromAddress,
            recipient: sub.email,
            subject,
            textContent,
            htmlContent,
            unsubscribeUrl,
          });
        }),
      );

      for (const ok of results) {
        if (ok) sent += 1;
        else failed += 1;
      }
    }

    return jsonResponse(
      { ok: true, sent, failed, total: activeSubs.length, provider },
      200,
      corsHeaders,
    );
  } catch (err) {
    console.error('notify-subscribers error:', err);
    return jsonResponse({ ok: false, error: 'Unexpected error broadcasting alerts.' }, 500, corsHeaders);
  }
});