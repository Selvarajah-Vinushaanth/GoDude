import { NextFunction, Request, Response } from 'express';
import { query } from '../db/pool.js';
import { AuthTokenPayload, verifyAccessToken } from '../services/auth.service.js';

export interface AuthenticatedRequest extends Request {
  user?: AuthTokenPayload;
}

export function requireAuth(
  req: AuthenticatedRequest,
  res: Response,
  next: NextFunction
): void {
  const header = req.headers.authorization;
  if (!header || !header.startsWith('Bearer ')) {
    res.status(401).json({ error: 'Authentication required' });
    return;
  }

  const token = header.slice('Bearer '.length).trim();
  try {
    req.user = verifyAccessToken(token);
    next();
  } catch {
    res.status(401).json({ error: 'Invalid or expired access token' });
  }
}

export function requireRole(...allowedRoles: string[]) {
  return async (
    req: AuthenticatedRequest,
    res: Response,
    next: NextFunction
  ): Promise<void> => {
    if (!req.user) {
      res.status(401).json({ error: 'Authentication required' });
      return;
    }

    // Signed Admin Panel bridge JWTs are minted exclusively with shared JWT_ACCESS_SECRET
    if (
      req.user.adminBridge === true &&
      req.user.role === 'admin' &&
      allowedRoles.includes('admin')
    ) {
      next();
      return;
    }

    try {
      const userRes = await query<{ role: string }>(
        'SELECT role FROM users WHERE id = $1 LIMIT 1',
        [req.user.sub]
      );
      const currentRole = userRes.rows[0]?.role;
      if (!currentRole || !allowedRoles.includes(currentRole)) {
        res.status(403).json({
          error:
            'This account does not have access to this partner console. Enable Dual Partner Mode or sign in with a matching partner account.',
        });
        return;
      }
      req.user.role = currentRole;
      next();
    } catch {
      res.status(500).json({ error: 'Failed to verify account role' });
    }
  };
}
