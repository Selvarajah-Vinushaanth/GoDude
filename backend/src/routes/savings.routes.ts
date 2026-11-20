import { Router } from 'express';
import { z } from 'zod';
import { AuthenticatedRequest, requireAuth } from '../middleware/auth.js';
import {
  donateSavingsToCharity,
  getSavingsLedgerForUser,
  withdrawSavingsToBank,
} from '../services/savings.service.js';

import { getDeliveryConfig } from '../services/food.service.js';

export const savingsRouter = Router();
savingsRouter.use(requireAuth);

savingsRouter.get('/summary', async (req: AuthenticatedRequest, res) => {
  try {
    const [ledger, cfg] = await Promise.all([
      getSavingsLedgerForUser(req.user!.sub),
      getDeliveryConfig(),
    ]);
    res.json({
      ...ledger,
      savingsPct: Number(cfg.savings_pct ?? 10),
    });
  } catch (err) {
    res.status(500).json({
      error: err instanceof Error ? err.message : 'Failed to fetch savings ledger',
    });
  }
});

const withdrawSchema = z.object({
  amountLKR: z.number().int().min(200),
  bankAccountId: z.string().uuid(),
});

savingsRouter.post('/withdraw', async (req: AuthenticatedRequest, res) => {
  try {
    const data = withdrawSchema.parse(req.body);
    const receipt = await withdrawSavingsToBank({
      userId: req.user!.sub,
      amountLKR: data.amountLKR,
      bankAccountId: data.bankAccountId,
    });
    res.status(201).json({ ok: true, receipt });
  } catch (err) {
    res.status(400).json({
      error: err instanceof Error ? err.message : 'Withdrawal failed',
    });
  }
});

const donateSchema = z.object({
  amountLKR: z.number().int().min(50),
  charityId: z.string().min(2),
});

savingsRouter.post('/donate', async (req: AuthenticatedRequest, res) => {
  try {
    const data = donateSchema.parse(req.body);
    const receipt = await donateSavingsToCharity({
      userId: req.user!.sub,
      amountLKR: data.amountLKR,
      charityId: data.charityId,
    });
    res.status(201).json({ ok: true, receipt });
  } catch (err) {
    res.status(400).json({
      error: err instanceof Error ? err.message : 'Donation failed',
    });
  }
});
