// Supabase Edge Function: submit-feedback
// Purpose: Validates citizen feedback, checks honeypot & optional Turnstile CAPTCHA,
//          applies simple per-email rate limiting, saves submission to PostgreSQL,
//          and dispatches email notification via Resend or Brevo to
//          ootc.climatechangetaskforce@gmail.com.

import { createClient } from 'https://esm.sh/@supabase/supabase-js@2';

const ALLOWED_CATEGORIES = new Set([
  'Inquiry',
  'Field Report',
  'Suggestion',
  'Technical Issue',
]);

const EMAIL_RE = /^[^\s@]+@[^\s@]+\.[^\s@]+$/;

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

async function verifyTurnstile(token: string, secret: string, remoteIp: string): Promise<boolean> {
  const form = new URLSearchParams();
  form.set('secret', secret);
  form.set('response', token);
  if (remoteIp) form.set('remoteip', remoteIp);

  const res = await fetch('https://challenges.cloudflare.com/turnstile/v0/siteverify', {
    method: 'POST',
    body: form,
  });
  if (!res.ok) return false;
  const data = await res.json();
  return Boolean(data && data.success);
}

async function sendNotificationEmail(payload: {
  id: string;
  name: string;
  email: string;
  sector: string;
  category: string;
  subject: string;
  message: string;
  submittedDate: string;
}): Promise<{ status: 'sent' | 'failed' | 'logged_only'; error: string | null }> {
  const resendKey = Deno.env.get('RESEND_API_KEY') || '';
  const brevoKey = Deno.env.get('BREVO_API_KEY') || '';
  const fromAddress = Deno.env.get('EMAIL_FROM') || 'CCTF Philippines Portal <alerts@example.org>';
  const adminRecipient =
    Deno.env.get('ADMIN_FEEDBACK_EMAIL') || 'ootc.climatechangetaskforce@gmail.com';

  if (!resendKey && !brevoKey) {
    return { status: 'logged_only', error: null };
  }

  const emailSubject = `[CCTF Feedback | ${payload.category}] ${payload.subject}`;
  const textBody = [
    `New Public Feedback Submission (${payload.id})`,
    `Date: ${payload.submittedDate}`,
    `From: ${payload.name} <${payload.email}>`,
    `Region / Sector: ${payload.sector}`,
    `Category: ${payload.category}`,
    `Subject: ${payload.subject}`,
    '',
    'Message:',
    payload.message,
  ].join('\n');

  const htmlBody = `
    <div style="font-family: Inter, Arial, sans-serif; max-width: 640px; margin: 0 auto; border: 1px solid #DFC27D; border-radius: 12px; overflow: hidden;">
      <div style="background-color: #01665E; color: #FFFFFF; padding: 18px 24px;">
        <h2 style="margin: 0; font-size: 18px;">CCTF Philippines — New Feedback Submission</h2>
        <p style="margin: 4px 0 0; font-size: 12px; opacity: 0.9;">Reference: ${escapeHtml(payload.id)} &bull; ${escapeHtml(payload.submittedDate)}</p>
      </div>
      <div style="padding: 20px 24px; color: #1f2937; font-size: 14px; line-height: 1.6;">
        <table style="width: 100%; border-collapse: collapse; margin-bottom: 16px; font-size: 13px;">
          <tr><td style="padding: 6px 0; font-weight: 700; width: 140px;">Sender:</td><td>${escapeHtml(payload.name)} (${escapeHtml(payload.email)})</td></tr>
          <tr><td style="padding: 6px 0; font-weight: 700;">Region / Sector:</td><td>${escapeHtml(payload.sector)}</td></tr>
          <tr><td style="padding: 6px 0; font-weight: 700;">Category:</td><td>${escapeHtml(payload.category)}</td></tr>
          <tr><td style="padding: 6px 0; font-weight: 700;">Subject:</td><td>${escapeHtml(payload.subject)}</td></tr>
        </table>
        <div style="background: #F5F5F5; border-left: 4px solid #35978F; padding: 14px 16px; border-radius: 6px; white-space: pre-wrap;">${escapeHtml(payload.message)}</div>
        <p style="font-size: 11px; color: #64748b; margin-top: 18px;">Reply directly to this email to respond to ${escapeHtml(payload.name)}.</p>
      </div>
    </div>
  `;

  try {
    if (resendKey) {
      const res = await fetch('https://api.resend.com/emails', {
        method: 'POST',
        headers: {
          Authorization: `Bearer ${resendKey}`,
          'Content-Type': 'application/json',
        },
        body: JSON.stringify({
          from: fromAddress,
          to: [adminRecipient],
          reply_to: payload.email,
          subject: emailSubject,
          text: textBody,
          html: htmlBody,
        }),
      });
      if (!res.ok) {
        const errText = await res.text();
        return { status: 'failed', error: `Resend HTTP ${res.status}: ${errText.slice(0, 240)}` };
      }
      return { status: 'sent', error: null };
    }

    // Fallback: Brevo transactional API
    const senderMatch = fromAddress.match(/^(.*)<([^>]+)>$/);
    const senderName = senderMatch ? senderMatch[1].trim() : 'CCTF Philippines Portal';
    const senderEmail = senderMatch ? senderMatch[2].trim() : fromAddress.trim();

    const res = await fetch('https://api.brevo.com/v3/smtp/email', {
      method: 'POST',
      headers: {
        'api-key': brevoKey,
        'Content-Type': 'application/json',
      },
      body: JSON.stringify({
        sender: { name: senderName, email: senderEmail },
        to: [{ email: adminRecipient }],
        replyTo: { email: payload.email, name: payload.name },
        subject: emailSubject,
        textContent: textBody,
        htmlContent: htmlBody,
      }),
    });
    if (!res.ok) {
      const errText = await res.text();
      return { status: 'failed', error: `Brevo HTTP ${res.status}: ${errText.slice(0, 240)}` };
    }
    return { status: 'sent', error: null };
  } catch (err) {
    return {
      status: 'failed',
      error: err instanceof Error ? err.message.slice(0, 240) : 'Email dispatch error',
    };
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
    const serviceRoleKey = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY') || '';
    if (!supabaseUrl || !serviceRoleKey) {
      return jsonResponse({ ok: false, error: 'Server environment is missing Supabase keys.' }, 500, corsHeaders);
    }

    const body = await req.json().catch(() => null);
    if (!body || typeof body !== 'object') {
      return jsonResponse({ ok: false, error: 'Invalid JSON request payload.' }, 400, corsHeaders);
    }

    // Honeypot spam trap: return success silently if bot filled hidden field
    if (String(body.hp || '').trim() !== '') {
      return jsonResponse({ ok: true, id: 'dropped', emailStatus: 'logged_only' }, 200, corsHeaders);
    }

    const name = String(body.name || '').trim();
    const email = String(body.email || '').trim().toLowerCase();
    const sector = String(body.sector || 'National / General').trim().slice(0, 200);
    const category = String(body.category || 'Inquiry').trim();
    const subject = String(body.subject || '').trim();
    const message = String(body.message || '').trim();
    const turnstileToken = String(body.turnstileToken || '').trim();

    if (!name || name.length > 200) {
      return jsonResponse({ ok: false, error: 'Please provide a valid full name (1–200 characters).' }, 400, corsHeaders);
    }
    if (!EMAIL_RE.test(email) || email.length > 254) {
      return jsonResponse({ ok: false, error: 'Please provide a valid email address.' }, 400, corsHeaders);
    }
    if (!ALLOWED_CATEGORIES.has(category)) {
      return jsonResponse({ ok: false, error: 'Invalid feedback category.' }, 400, corsHeaders);
    }
    if (!subject || subject.length > 250) {
      return jsonResponse({ ok: false, error: 'Please provide a subject (1–250 characters).' }, 400, corsHeaders);
    }
    if (!message || message.length > 5000) {
      return jsonResponse({ ok: false, error: 'Please provide a message (1–5000 characters).' }, 400, corsHeaders);
    }

    // Optional Cloudflare Turnstile verification when configured
    const turnstileSecret = Deno.env.get('TURNSTILE_SECRET_KEY') || '';
    if (turnstileSecret) {
      const ip = (req.headers.get('x-forwarded-for') || '').split(',')[0].trim();
      const passed = turnstileToken ? await verifyTurnstile(turnstileToken, turnstileSecret, ip) : false;
      if (!passed) {
        return jsonResponse({ ok: false, error: 'CAPTCHA verification failed. Please try again.' }, 400, corsHeaders);
      }
    }

    const adminClient = createClient(supabaseUrl, serviceRoleKey, {
      auth: { persistSession: false, autoRefreshToken: false },
    });

    // Basic per-email rate limit (max 5 submissions per 10 minutes)
    const tenMinAgo = new Date(Date.now() - 10 * 60 * 1000).toISOString();
    const { count: recentCount } = await adminClient
      .from('feedback_submissions')
      .select('id', { count: 'exact', head: true })
      .ilike('email', email)
      .gte('created_at', tenMinAgo);

    if ((recentCount ?? 0) >= 5) {
      return jsonResponse(
        { ok: false, error: 'Too many submissions received recently. Please wait 10 minutes and try again.' },
        429,
        corsHeaders,
      );
    }

    const submissionId = `FB-${Date.now()}`;
    const submittedDate = new Date().toISOString().slice(0, 10);

    // 1. Always persist to PostgreSQL first so no citizen inquiry is ever lost
    const { error: insertErr } = await adminClient.from('feedback_submissions').insert({
      id: submissionId,
      name,
      email,
      sector: sector || 'National / General',
      category,
      subject,
      message,
      submitted_date: submittedDate,
      email_status: 'pending',
      status: 'new',
    });

    if (insertErr) {
      console.error('Insert feedback failed:', insertErr);
      return jsonResponse({ ok: false, error: 'Unable to save feedback right now.' }, 500, corsHeaders);
    }

    // 2. Forward email to official CCTF inbox (Resend or Brevo)
    const emailResult = await sendNotificationEmail({
      id: submissionId,
      name,
      email,
      sector: sector || 'National / General',
      category,
      subject,
      message,
      submittedDate,
    });

    await adminClient
      .from('feedback_submissions')
      .update({
        email_status: emailResult.status,
        email_error: emailResult.error,
      })
      .eq('id', submissionId);

    return jsonResponse(
      {
        ok: true,
        id: submissionId,
        date: submittedDate,
        emailStatus: emailResult.status,
        message:
          emailResult.status === 'sent'
            ? 'Feedback received and emailed to the Task Force secretariat.'
            : 'Feedback securely logged in the Task Force portal database.',
      },
      200,
      corsHeaders,
    );
  } catch (err) {
    console.error('submit-feedback error:', err);
    return jsonResponse({ ok: false, error: 'Unexpected server error while processing feedback.' }, 500, corsHeaders);
  }
});