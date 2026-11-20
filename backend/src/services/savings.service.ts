import crypto from 'node:crypto';
import { query, withTransaction } from '../db/pool.js';

export function getColomboYearMonth(): string {
  const parts = new Intl.DateTimeFormat('en-CA', {
    timeZone: 'Asia/Colombo',
    year: 'numeric',
    month: '2-digit',
  }).formatToParts(new Date());
  const y = parts.find((p) => p.type === 'year')?.value ?? '2026';
  const m = parts.find((p) => p.type === 'month')?.value ?? '01';
  return `${y}-${m}`;
}

export async function getSavingsLedgerForUser(userId: string) {
  const currentMonth = getColomboYearMonth();

  const txRes = await query<{
    id: string;
    type: string;
    title: string;
    reference_id: string;
    tx_date: string;
    eligible_base_amount_lkr: number | null;
    amount_lkr: number;
    status: string;
    recipient_details: string | null;
  }>(
    `SELECT id, type, title, reference_id, tx_date, eligible_base_amount_lkr,
            amount_lkr, status, recipient_details
     FROM savings_transactions
     WHERE user_id = $1
     ORDER BY created_at DESC`,
    [userId]
  );

  let totalBalanceLKR = 0;
  let pendingBalanceLKR = 0;
  let currentMonthSavedLKR = 0;
  let totalWithdrawnLKR = 0;
  let totalDonatedLKR = 0;

  const transactions = txRes.rows.map((r) => {
    const amt = Number(r.amount_lkr);
    const isCompleted = r.status === 'Completed';
    if (isCompleted) {
      totalBalanceLKR += amt;
      if ((r.type === 'credit_order' || r.type === 'credit_ride') && r.tx_date.startsWith(currentMonth)) {
        currentMonthSavedLKR += amt;
      } else if (r.type === 'withdrawal_bank') {
        totalWithdrawnLKR += Math.abs(amt);
      } else if (r.type === 'donation_charity') {
        totalDonatedLKR += Math.abs(amt);
      }
    } else if (r.status === 'Pending' && (r.type === 'credit_order' || r.type === 'credit_ride')) {
      pendingBalanceLKR += Math.max(0, amt);
    }

    return {
      id: r.id,
      type: r.type,
      title: r.title,
      referenceId: r.reference_id,
      date: r.tx_date,
      eligibleBaseAmountLKR: r.eligible_base_amount_lkr,
      amountLKR: amt,
      status: r.status,
      recipientDetails: r.recipient_details,
    };
  });

  return {
    currentYearMonth: currentMonth,
    summary: {
      totalBalanceLKR: Math.max(0, totalBalanceLKR),
      pendingBalanceLKR: Math.max(0, pendingBalanceLKR),
      currentMonthSavedLKR,
      totalWithdrawnLKR,
      totalDonatedLKR,
    },
    transactions,
  };
}

export async function withdrawSavingsToBank(params: {
  userId: string;
  amountLKR: number;
  bankAccountId: string;
}) {
  const amount = Math.round(params.amountLKR);
  if (amount < 200) {
    throw new Error('Minimum bank withdrawal amount is LKR 200.');
  }

  const currentMonth = getColomboYearMonth();

  return withTransaction(async (client) => {
    // Lock user row to prevent concurrent double-withdrawal race conditions
    const userRes = await client.query<{ last_withdrawal_month: string | null }>(
      'SELECT last_withdrawal_month FROM users WHERE id = $1 FOR UPDATE',
      [params.userId]
    );
    const user = userRes.rows[0];
    if (!user) throw new Error('User not found.');
    if (user.last_withdrawal_month === currentMonth) {
      throw new Error(
        'Monthly withdrawal limit reached. GO dUDe allows one bank withdrawal per calendar month.'
      );
    }

    const bankRes = await client.query<{
      id: string;
      bank_name: string;
      account_number_masked: string;
    }>(
      'SELECT id, bank_name, account_number_masked FROM bank_accounts WHERE id = $1 AND user_id = $2',
      [params.bankAccountId, params.userId]
    );
    const bank = bankRes.rows[0];
    if (!bank) {
      throw new Error('Selected verified Sri Lankan bank account not found.');
    }

    const balRes = await client.query<{ balance: string }>(
      `SELECT COALESCE(SUM(amount_lkr), 0) AS balance
       FROM savings_transactions
       WHERE user_id = $1 AND status = 'Completed'`,
      [params.userId]
    );
    const balance = Number(balRes.rows[0]?.balance ?? 0);
    if (amount > balance) {
      throw new Error(
        `Requested amount exceeds available savings balance of LKR ${balance}.`
      );
    }

    const txId = `SAV-${crypto.randomInt(100000, 999999)}`;
    const refId = `WDR-GD-${crypto.randomInt(1000, 9999)}`;

    await client.query(
      `INSERT INTO savings_transactions (
        id, user_id, type, title, reference_id, amount_lkr, status, recipient_details
      ) VALUES ($1, $2, 'withdrawal_bank', $3, $4, $5, 'Completed', $6)`,
      [
        txId,
        params.userId,
        `Monthly Bank Transfer · ${bank.bank_name}`,
        refId,
        -amount,
        `${bank.bank_name} (${bank.account_number_masked})`,
      ]
    );

    await client.query(
      'UPDATE users SET last_withdrawal_month = $2, updated_at = NOW() WHERE id = $1',
      [params.userId, currentMonth]
    );

    return {
      transactionId: txId,
      referenceId: refId,
      amountLKR: amount,
      bankName: bank.bank_name,
      accountMasked: bank.account_number_masked,
      lastWithdrawalMonth: currentMonth,
    };
  });
}

export async function donateSavingsToCharity(params: {
  userId: string;
  amountLKR: number;
  charityId: string;
}) {
  const amount = Math.round(params.amountLKR);
  if (amount < 50) {
    throw new Error('Minimum charity donation amount is LKR 50.');
  }

  return withTransaction(async (client) => {
    await client.query('SELECT id FROM users WHERE id = $1 FOR UPDATE', [params.userId]);

    const charityRes = await client.query<{
      id: string;
      name: string;
      registration_no: string;
    }>(
      'SELECT id, name, registration_no FROM charity_organizations WHERE id = $1',
      [params.charityId]
    );
    const charity = charityRes.rows[0];
    if (!charity) throw new Error('Verified Sri Lankan charity not found.');

    const balRes = await client.query<{ balance: string }>(
      `SELECT COALESCE(SUM(amount_lkr), 0) AS balance
       FROM savings_transactions
       WHERE user_id = $1 AND status = 'Completed'`,
      [params.userId]
    );
    const balance = Number(balRes.rows[0]?.balance ?? 0);
    if (amount > balance) {
      throw new Error(
        `Donation amount exceeds available savings balance of LKR ${balance}.`
      );
    }

    const txId = `SAV-${crypto.randomInt(100000, 999999)}`;
    const refId = `DON-GD-${crypto.randomInt(1000, 9999)}`;

    await client.query(
      `INSERT INTO savings_transactions (
        id, user_id, type, title, reference_id, amount_lkr, status, recipient_details
      ) VALUES ($1, $2, 'donation_charity', $3, $4, $5, 'Completed', $6)`,
      [
        txId,
        params.userId,
        `Social Cause Donation · ${charity.name}`,
        refId,
        -amount,
        `${charity.name} (${charity.registration_no})`,
      ]
    );

    await client.query(
      `UPDATE charity_organizations
       SET total_raised_on_platform_lkr = total_raised_on_platform_lkr + $2
       WHERE id = $1`,
      [charity.id, amount]
    );

    return {
      transactionId: txId,
      referenceId: refId,
      amountLKR: amount,
      charityName: charity.name,
    };
  });
}
