import { describe, expect, it, beforeEach } from 'vitest';
import { Cl } from '@stacks/transactions';

const accounts = simnet.getAccounts();
const deployer = accounts.get('deployer')!;
const user1 = accounts.get('wallet_1')!;
const user2 = accounts.get('wallet_2')!;
const user3 = accounts.get('wallet_3')!;

describe('Tiered Payment Contract Tests', () => {
  
  beforeEach(() => {
    simnet.setEpoch('3.0');
  });

  describe('Epoch Management', () => {
    it('should start a new epoch successfully', () => {
      const response = simnet.callPublicFn(
        'tiered-payment',
        'start-new-epoch',
        [Cl.uint(1000000)],
        deployer
      );
      
      expect(response.result).toBeOk(Cl.uint(1));
    });

    it('should not allow non-owner to start epoch', () => {
      const response = simnet.callPublicFn(
        'tiered-payment',
        'start-new-epoch',
        [Cl.uint(1000000)],
        user1
      );
      
      expect(response.result).toBeErr(Cl.uint(100)); // err-owner-only
    });

    it('should prevent starting epoch when one is active', () => {
      simnet.callPublicFn('tiered-payment', 'start-new-epoch', [Cl.uint(1000000)], deployer);
      
      const response = simnet.callPublicFn(
        'tiered-payment',
        'start-new-epoch',
        [Cl.uint(500000)],
        deployer
      );
      
      expect(response.result).toBeErr(Cl.uint(106)); // err-epoch-not-active
    });
  });

  describe('Score Submission', () => {
    beforeEach(() => {
      simnet.callPublicFn('tiered-payment', 'start-new-epoch', [Cl.uint(1000000)], deployer);
    });

    it('should assign tier 1 for score 50', () => {
      const response = simnet.callPublicFn(
        'tiered-payment',
        'submit-score',
        [Cl.principal(user1), Cl.uint(50)],
        deployer
      );
      
      expect(response.result).toBeOk(
        Cl.tuple({ tier: Cl.uint(1), 'weighted-score': Cl.uint(50) })
      );
    });

    it('should assign tier 2 for score 300', () => {
      const response = simnet.callPublicFn(
        'tiered-payment',
        'submit-score',
        [Cl.principal(user1), Cl.uint(300)],
        deployer
      );
      
      expect(response.result).toBeOk(
        Cl.tuple({ tier: Cl.uint(2), 'weighted-score': Cl.uint(600) })
      );
    });

    it('should assign tier 5 for score 10000', () => {
      const response = simnet.callPublicFn(
        'tiered-payment',
        'submit-score',
        [Cl.principal(user1), Cl.uint(10000)],
        deployer
      );
      
      expect(response.result).toBeOk(
        Cl.tuple({ tier: Cl.uint(5), 'weighted-score': Cl.uint(100000) })
      );
    });

    it('should not allow non-owner to submit scores', () => {
      const response = simnet.callPublicFn(
        'tiered-payment',
        'submit-score',
        [Cl.principal(user2), Cl.uint(500)],
        user1
      );
      
      expect(response.result).toBeErr(Cl.uint(100)); // err-owner-only
    });
  });

  describe('Payment Calculation', () => {
    beforeEach(() => {
      simnet.callPublicFn('tiered-payment', 'start-new-epoch', [Cl.uint(1000000)], deployer);
    });

    it('should calculate correct payment for single user', () => {
      simnet.callPublicFn('tiered-payment', 'submit-score', 
        [Cl.principal(user1), Cl.uint(100)], deployer);
      
      const payment = simnet.callReadOnlyFn(
        'tiered-payment',
        'calculate-payment',
        [Cl.principal(user1), Cl.uint(1)],
        deployer
      );
      
      expect(payment.result).toBeOk(Cl.uint(1000000)); // Gets full pool
    });

    it('should distribute payment proportionally among users', () => {
      // User1: score 100, tier 1, weighted = 100
      simnet.callPublicFn('tiered-payment', 'submit-score',
        [Cl.principal(user1), Cl.uint(100)], deployer);
      
      // User2: score 300, tier 2, weighted = 600
      simnet.callPublicFn('tiered-payment', 'submit-score',
        [Cl.principal(user2), Cl.uint(300)], deployer);
      
      // Total weighted = 700, pool = 1000000
      // User1 should get: (100/700) * 1000000 = 142857
      const payment1 = simnet.callReadOnlyFn(
        'tiered-payment',
        'calculate-payment',
        [Cl.principal(user1), Cl.uint(1)],
        deployer
      );
      
      expect(payment1.result).toBeOk(Cl.uint(142857));
      
      // User2 should get: (600/700) * 1000000 = 857142
      const payment2 = simnet.callReadOnlyFn(
        'tiered-payment',
        'calculate-payment',
        [Cl.principal(user2), Cl.uint(1)],
        deployer
      );
      
      expect(payment2.result).toBeOk(Cl.uint(857142));
    });
  });

  describe('Payment Claiming', () => {
    beforeEach(() => {
      simnet.callPublicFn('tiered-payment', 'start-new-epoch', [Cl.uint(1000000)], deployer);
      simnet.callPublicFn('tiered-payment', 'submit-score',
        [Cl.principal(user1), Cl.uint(100)], deployer);
    });

    it('should allow user to claim payment', () => {
      const response = simnet.callPublicFn(
        'tiered-payment',
        'claim-payment',
        [Cl.uint(1)],
        user1
      );
      
      expect(response.result).toBeOk(Cl.uint(1000000));
    });

    it('should prevent double claiming', () => {
      simnet.callPublicFn('tiered-payment', 'claim-payment', [Cl.uint(1)], user1);
      
      const response = simnet.callPublicFn(
        'tiered-payment',
        'claim-payment',
        [Cl.uint(1)],
        user1
      );
      
      expect(response.result).toBeErr(Cl.uint(107)); // err-already-claimed
    });

    it('should error when user has no score', () => {
      const response = simnet.callPublicFn(
        'tiered-payment',
        'claim-payment',
        [Cl.uint(1)],
        user3
      );
      
      expect(response.result).toBeErr(Cl.uint(101)); // err-not-found
    });
  });

  describe('Tier Configuration', () => {
    it('should read tier config correctly', () => {
      const tier1 = simnet.callReadOnlyFn(
        'tiered-payment',
        'get-tier-config',
        [Cl.uint(1)],
        deployer
      );
      
      expect(tier1.result).toBeOk(
        Cl.some(Cl.tuple({
          'min-score': Cl.uint(0),
          'max-score': Cl.uint(100),
          'multiplier': Cl.uint(1)
        }))
      );
    });

    it('should allow owner to update tier config', () => {
      const response = simnet.callPublicFn(
        'tiered-payment',
        'update-tier-config',
        [Cl.uint(1), Cl.uint(0), Cl.uint(150), Cl.uint(2)],
        deployer
      );
      
      expect(response.result).toBeOk(Cl.bool(true));
    });
  });

  describe('Batch Operations', () => {
    beforeEach(() => {
      simnet.callPublicFn('tiered-payment', 'start-new-epoch', [Cl.uint(1000000)], deployer);
    });

    it('should batch submit scores for multiple users', () => {
      const response = simnet.callPublicFn(
        'tiered-payment',
        'batch-submit-scores',
        [
          Cl.list([Cl.principal(user1), Cl.principal(user2), Cl.principal(user3)]),
          Cl.list([Cl.uint(100), Cl.uint(300), Cl.uint(800)])
        ],
        deployer
      );
      
      expect(response.result).toBeOk(
        Cl.list([Cl.bool(true), Cl.bool(true), Cl.bool(true)])
      );
    });
  });
});