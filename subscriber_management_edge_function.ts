// Supabase Edge Function: manage-subscribers
// Purpose: Handles public email alert subscriptions (POST) with deduplication
//          and optional welcome email, plus RA 10173-compliant one-click
//          unsubscribe via UUID token (GET ?token=... or POST { action: 'unsubscribe' }).

import { createClient } from 'https://esm.sh/@supabase/supabase-js@2';

const EMAIL_RE = /^[^\s@]+@[^\s@]+\.[^\s@]+$/;
const UUID_RE = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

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
    'Access-Control-Allow-Methods': 'GET, POST, OPTIONS',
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

function htmlPage(title: string, heading: string, detail: string, accent = '#01665E'): Response {
  const siteUrl = Deno.env.get('SITE_PUBLIC_URL') || '';
  const safeSiteLink = /^https?:\/\//i.test(siteUrl) ? siteUrl : '';
  const html = `<!DOCTYPE html>
<html lang="en">
<head>
  <meta charset="UTF-8" />
  <meta name="viewport" content="width=device-width, initial-scale=1.0" />
  <title>${escapeHtml(title)}</title>
</head>
<body style="font-family: Inter, Arial, sans-serif; background: #F5F5F5; margin: 0; padding: 48px 16px; color: #1f2937;">
  <div style="max-width: 480px; margin: 0 auto; background: #FFFFFF; border: 1.5px solid #DFC27D; border-radius: 16px; padding: 32px; text-align: center;">
    <div style="display:inline-block; background:${accent}; color:#FFFFFF; padding:6px 14px; border-radius:9999px; font-size:11px; font-weight:700; letter-spacing:0.06em; text-transform:uppercase; margin-bottom:16px;">CCTF Philippines</div>
    <h1 style="margin: 0 0 12px; font-size: 22px; color: #0f172a;">${escapeHtml(heading)}</h1>
    <p style="margin: 0 0 24px; font-size: 14px; line-height: 1.6; color: #475569;">${escapeHtml(detail)}</p>
    ${safeSiteLink ? `<a href="${escapeHtml(safeSiteLink)}" style="display:inline-block; padding:10px 20px; border-radius:8px; background:${accent}; color:#FFFFFF; text-decoration:none; font-size:13px; font-weight:700;">Return to Portal</a>` : ''}
  </div>
</body>
</html>`;
  return new Response(html, {
    status: 200,
    headers: { 'Content-Type': 'text/html; charset=utf-8' },
  });
}

async function sendWelcomeEmail(
  recipient: string,
  unsubscribeUrl: string,
): Promise<boolean> {
  const resendKey = Deno.env.get('RESEND_API_KEY') || '';
  const brevoKey = Deno.env.get('BREVO_API_KEY') || '';
  const fromAddress = Deno.env.get('EMAIL_FROM') || 'CCTF Philippines Portal <alerts@example.org>';
  if (!resendKey && !brevoKey) return false;

  const subject = 'Subscribed to CCTF Philippines Official Alerts';
  const textContent = `You are now subscribed to official Climate Change Task Force (CCTF) Philippines alerts.\n\nTo unsubscribe at any time, visit:\n${unsubscribeUrl}`;
  const htmlContent = `
    <div style="font-family: Inter, Arial, sans-serif; max-width: 560px; margin: 0 auto; border: 1px solid #DFC27D; border-radius: 12px; overflow: hidden;">
      <div style="background: #01665E; color: #FFFFFF; padding: 18px 24px;">
        <h2 style="margin: 0; font-size: 18px;">Subscription Confirmed</h2>
      </div>
      <div style="padding: 20px 24px; color: #1f2937; font-size: 14px; line-height: 1.6;">
        <p>Thank you for subscribing to official alerts from the <strong>Climate Change Task Force (CCTF) Philippines</strong>.</p>
        <p>You will receive notifications when new national briefings, regional updates, or policy issuances are published.</p>
        <hr style="border: 0; border-top: 1px solid #e2e8f0; margin: 18px 0;" />
        <p style="font-size: 11px; color: #64748b;">No longer wish to receive updates? <a href="${escapeHtml(unsubscribeUrl)}" style="color: #01665E;">Unsubscribe in one click</a>.</p>
      </div>
    </div>
  `;

  try {
    if (resendKey) {
      const res = await fetch('https://api.resend.com/emails', {
        method: 'POST',
        headers: { Authorization: `Bearer ${resendKey}`, 'Content-Type': 'application/json' },
        body: JSON.stringify({ from: fromAddress, to: [recipient], subject, text: textContent, html: htmlContent }),
      });
      return res.ok;
    }

    const senderMatch = fromAddress.match(/^(.*)<([^>]+)>$/);
    const senderName = senderMatch ? senderMatch[1].trim() : 'CCTF Philippines Portal';
    const senderEmail = senderMatch ? senderMatch[2].trim() : fromAddress.trim();
    const res = await fetch('https://api.brevo.com/v3/smtp/email', {
      method: 'POST',
      headers: { 'api-key': brevoKey, 'Content-Type': 'application/json' },
      body: JSON.stringify({
        sender: { name: senderName, email: senderEmail },
        to: [{ email: recipient }],
        subject,
        textContent,
        htmlContent,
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

  const supabaseUrl = Deno.env.get('SUPABASE_URL') || '';
  const serviceRoleKey = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY') || '';
  if (!supabaseUrl || !serviceRoleKey) {
    return jsonResponse({ ok: false, error: 'Server missing Supabase configuration.' }, 500, corsHeaders);
  }

  const adminClient = createClient(supabaseUrl, serviceRoleKey, {
    auth: { persistSession: false, autoRefreshToken: false },
  });

  // One-click unsubscribe clicked from an email link (GET ?token=<uuid>)
  if (req.method === 'GET') {
    const url = new URL(req.url);
    const token = (url.searchParams.get('token') || '').trim();
    if (!UUID_RE.test(token)) {
      return htmlPage(
        'Invalid Unsubscribe Link',
        'Invalid Unsubscribe Link',
        'This unsubscribe link is incomplete or invalid. Please contact ootc.climatechangetaskforce@gmail.com for assistance.',
        '#8C510A',
      );
    }

    const { data, error } = await adminClient
      .from('subscribers')
      .update({ status: 'unsubscribed' })
      .eq('unsubscribe_token', token)
      .select('email')
      .maybeSingle();

    if (error || !data) {
      return htmlPage(
        'Link Not Found',
        'Subscription Not Found',
        'We could not find an active subscription matching this link. You may already be unsubscribed.',
        '#BF812D',
      );
    }

    return htmlPage(
      'Unsubscribed — CCTF Philippines',
      'You Have Been Unsubscribed',
      `${data.email} will no longer receive automated Task Force portal alerts. You may re-subscribe at any time on the website.`,
      '#2D6A4F',
    );
  }

  if (req.method !== 'POST') {
    return jsonResponse({ ok: false, error: 'Method not allowed.' }, 405, corsHeaders);
  }

  try {
    const body = await req.json().catch(() => null);
    if (!body || typeof body !== 'object') {
      return jsonResponse({ ok: false, error: 'Invalid request body.' }, 400, corsHeaders);
    }

    const action = String(body.action || 'subscribe').toLowerCase();

    if (action === 'unsubscribe') {
      const token = String(body.token || '').trim();
      if (!UUID_RE.test(token)) {
        return jsonResponse({ ok: false, error: 'Invalid unsubscribe token.' }, 400, corsHeaders);
      }
      await adminClient.from('subscribers').update({ status: 'unsubscribed' }).eq('unsubscribe_token', token);
      return jsonResponse({ ok: true, message: 'Unsubscribed successfully.' }, 200, corsHeaders);
    }

    // Subscribe flow
    if (String(body.hp || '').trim() !== '') {
      return jsonResponse({ ok: true, alreadySubscribed: false }, 200, corsHeaders);
    }

    const email = String(body.email || '').trim().toLowerCase();
    if (!EMAIL_RE.test(email) || email.length > 254) {
      return jsonResponse({ ok: false, error: 'Please enter a valid email address.' }, 400, corsHeaders);
    }

    const { data: existing } = await adminClient
      .from('subscribers')
      .select('id, status, unsubscribe_token')
      .ilike('email', email)
      .maybeSingle();

    const today = new Date().toISOString().slice(0, 10);
    let token = existing?.unsubscribe_token || crypto.randomUUID();

    if (existing) {
      if (existing.status === 'active') {
        return jsonResponse(
          { ok: true, alreadySubscribed: true, message: 'This email address is already subscribed.' },
          200,
          corsHeaders,
        );
      }
      token = crypto.randomUUID();
      const { error: updErr } = await adminClient
        .from('subscribers')
        .update({ status: 'active', subscribed_at: today, unsubscribe_token: token })
        .eq('id', existing.id);
      if (updErr) {
        return jsonResponse({ ok: false, error: 'Could not reactivate subscription.' }, 500, corsHeaders);
      }
    } else {
      const { data: inserted, error: insErr } = await adminClient
        .from('subscribers')
        .insert({ email, status: 'active', subscribed_at: today, unsubscribe_token: token })
        .select('unsubscribe_token')
        .single();
      if (insErr) {
        if (insErr.code === '23505') {
          return jsonResponse(
            { ok: true, alreadySubscribed: true, message: 'This email address is already subscribed.' },
            200,
            corsHeaders,
          );
        }
        return jsonResponse({ ok: false, error: 'Could not save subscription.' }, 500, corsHeaders);
      }
      token = inserted.unsubscribe_token;
    }

    const unsubscribeUrl = `${supabaseUrl}/functions/v1/manage-subscribers?token=${encodeURIComponent(token)}`;
    await sendWelcomeEmail(email, unsubscribeUrl);

    return jsonResponse(
      { ok: true, alreadySubscribed: false, message: 'Subscription confirmed. You will receive official Task Force updates.' },
      200,
      corsHeaders,
    );
  } catch (err) {
    console.error('manage-subscribers error:', err);
    return jsonResponse({ ok: false, error: 'Unexpected error processing subscription.' }, 500, corsHeaders);
  }
});