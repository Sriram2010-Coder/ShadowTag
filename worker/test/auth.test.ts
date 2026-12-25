import { describe, expect, it } from 'vitest';
import { hashPassword, verifyPassword } from '../src/auth.js';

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
});
