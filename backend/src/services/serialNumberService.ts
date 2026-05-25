import { prisma } from '../index';

const MAX_SERIAL = 1000;

function formatDayMonth(date: Date): string {
  const d = date.getDate().toString().padStart(2, '0');
  const m = (date.getMonth() + 1).toString().padStart(2, '0');
  return `${d}${m}`;
}

function isSameDay(a: Date, b: Date): boolean {
  return (
    a.getFullYear() === b.getFullYear() &&
    a.getMonth() === b.getMonth() &&
    a.getDate() === b.getDate()
  );
}

/** Use this inside a prisma.$transaction for atomic serial + order creation. */
export async function getNextSerialNumberInTx(
  tx: Omit<typeof prisma, '$connect' | '$disconnect' | '$on' | '$transaction' | '$use' | '$extends'>,
  branchId: string,
): Promise<{ serialNumber: number; simpleOrderNumber: string; formattedSerial: string }> {
  const branch = await tx.branch.findUnique({
    where: { id: branchId },
    select: { currentSerialNumber: true, serialDate: true },
  });

  if (!branch) throw new Error('Branch not found');

  const now = new Date();
  const isNewDay = !isSameDay(branch.serialDate, now);
  const nextSerial = isNewDay ? 1 : (branch.currentSerialNumber >= MAX_SERIAL ? 1 : branch.currentSerialNumber + 1);

  await tx.branch.update({
    where: { id: branchId },
    data: { currentSerialNumber: nextSerial, serialNumberUpdatedAt: now, serialDate: now },
  });

  const dayMonth = formatDayMonth(now);
  return {
    serialNumber: nextSerial,
    simpleOrderNumber: `#${nextSerial}`,
    formattedSerial: `#${nextSerial}-${dayMonth}`,
  };
}

/** Convenience wrapper for non-transactional callers (e.g. web order in index.ts). */
export async function getNextSerialNumber(branchId: string): Promise<{
  serialNumber: number;
  simpleOrderNumber: string;
  formattedSerial: string;
}> {
  return prisma.$transaction((tx) => getNextSerialNumberInTx(tx, branchId));
}

export async function getCurrentSerialNumber(branchId: string): Promise<{
  serialNumber: number;
  simpleOrderNumber: string;
  formattedSerial: string;
}> {
  const branch = await prisma.branch.findUnique({
    where: { id: branchId },
    select: { currentSerialNumber: true, serialDate: true },
  });

  if (!branch) throw new Error('Branch not found');

  const now = new Date();
  const isNewDay = !isSameDay(branch.serialDate, now);
  const serial = isNewDay ? 0 : branch.currentSerialNumber;
  const dayMonth = formatDayMonth(now);

  return {
    serialNumber: serial,
    simpleOrderNumber: `#${serial}`,
    formattedSerial: `#${serial}-${dayMonth}`,
  };
}

export function formatSerialNumber(
  serialNumber: number,
  date: Date = new Date()
): { simpleOrderNumber: string; formattedSerial: string } {
  const dayMonth = formatDayMonth(date);
  return {
    simpleOrderNumber: `#${serialNumber}`,
    formattedSerial: `#${serialNumber}-${dayMonth}`,
  };
}
