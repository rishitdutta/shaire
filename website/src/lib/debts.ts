/**
 * TypeScript port of the greedy minimum-cash-flow simplification used by the app
 * (`DebtSimplificationService.simplifyFromNetBalances` in
 * lib/services/debt_simplification_service.dart). Amounts are integer cents.
 */

export type Debt = {
  from: string;
  to: string;
  amount: number;
};

/** Net balance per person: positive = is owed money (creditor), negative = owes (debtor). */
export function netBalances(debts: Debt[], people: string[]): Map<string, number> {
  const net = new Map<string, number>(people.map((p) => [p, 0]));
  for (const { from, to, amount } of debts) {
    net.set(from, (net.get(from) ?? 0) - amount);
    net.set(to, (net.get(to) ?? 0) + amount);
  }
  return net;
}

export function simplifyFromNetBalances(net: Map<string, number>): Debt[] {
  const creditors: Array<[string, number]> = [];
  const debtors: Array<[string, number]> = [];

  for (const [person, balance] of net) {
    if (balance > 0) creditors.push([person, balance]);
    else if (balance < 0) debtors.push([person, -balance]);
  }

  // Largest amounts first, then walk both lists with two pointers.
  creditors.sort((a, b) => b[1] - a[1]);
  debtors.sort((a, b) => b[1] - a[1]);

  const result: Debt[] = [];
  let i = 0;
  let j = 0;

  while (i < debtors.length && j < creditors.length) {
    const [debtor, owes] = debtors[i];
    const [creditor, owed] = creditors[j];
    const amount = Math.min(owes, owed);

    if (amount > 0) result.push({ from: debtor, to: creditor, amount });

    const remainingDebt = owes - amount;
    const remainingCredit = owed - amount;

    if (remainingDebt <= 0) i++;
    else debtors[i] = [debtor, remainingDebt];

    if (remainingCredit <= 0) j++;
    else creditors[j] = [creditor, remainingCredit];
  }

  return result;
}

export function totalMoved(debts: Debt[]): number {
  return debts.reduce((sum, d) => sum + d.amount, 0);
}
