import { describe, expect, it } from 'vitest';
import {
  generateRecoveryCode,
  hashPassword,
  normalizeRecoveryCode,
  verifyPassword,
} from '../src/auth.js';

describe('Worker PBKDF2 Password Hashing', () => {
  it('hashes and verifies matching passwords and rejects wrong ones', async () => {
    const first = await hashPassword('hunter123');
    const second = await hashPassword('hunter123');

    // Different random salts produce different hashes
    expect(first.saltHex).not.toBe(second.saltHex);
    expect(first.hashHex).not.toBe(second.hashHex);

    expect(
      await verifyPassword('hunter123', first.hashHex, first.saltHex),
    ).toBe(true);
    expect(
      await verifyPassword('wrongpass', first.hashHex, first.saltHex),
    ).toBe(false);
  });

  it('generates and normalizes 8-char recovery codes and verifies hashes', async () => {
    const code = generateRecoveryCode();
    expect(code).toMatch(/^[A-Z2-9]{4}-[A-Z2-9]{4}$/);
    const normalized = normalizeRecoveryCode(` ${code.toLowerCase()} `);
    expect(normalized).toHaveLength(8);
    expect(normalized).not.toContain('-');

    const stored = await hashPassword(normalized);
    expect(await verifyPassword(normalized, stored.hashHex, stored.saltHex)).toBe(
      true,
    );
    expect(await verifyPassword('BADCODE1', stored.hashHex, stored.saltHex)).toBe(
      false,
    );
  });
});
