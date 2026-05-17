import { PrismaClient } from '@prisma/client';

const prisma = new PrismaClient();

interface PrintJob {
  orderId: string;
  orderNumber: string;
  type: 'KITCHEN' | 'DELIVERY' | 'WAITING' | 'INVOICE';
  copies: number;
  customerName?: string;
  customerPhone?: string;
  address?: string;
  areaName?: string;
  items: Array<{
    name: string;
    quantity: number;
    price: number;
    extras?: string;
    notes?: string;
  }>;
  total: number;
  paymentMethod?: string;
  createdAt: string;
}

class PrintSpooler {
  private queue: PrintJob[] = [];
  private isProcessing = false;

  async addJob(job: PrintJob) {
    for (let i = 0; i < job.copies; i++) {
      this.queue.push({ ...job, copies: 1 });
    }
    this.processQueue();
  }

  private async processQueue() {
    if (this.isProcessing || this.queue.length === 0) return;
    this.isProcessing = true;

    while (this.queue.length > 0) {
      const job = this.queue.shift()!;
      await this.printJob(job);
    }

    this.isProcessing = false;
  }

  private async printJob(job: PrintJob) {
    const printerType = job.type === 'KITCHEN' ? 'KITCHEN' :
                        job.type === 'DELIVERY' ? 'DELIVERY' :
                        job.type === 'WAITING' ? 'WAITING' : 'INVOICE';

    const printer = await prisma.printer.findFirst({
      where: { type: printerType, isActive: true, isDefault: true },
    });

    if (!printer) {
      console.log(`🖨️ No default printer for ${printerType}, simulating print`);
      await this.simulatePrint(job);
      return;
    }

    // In production, send to actual printer based on connection type
    if (printer.connection === 'SIMULATION') {
      await this.simulatePrint(job);
    } else if (printer.connection === 'USB') {
      await this.printUSB(printer.address, this.formatReceipt(job));
    } else if (printer.connection === 'NETWORK') {
      await this.printNetwork(printer.address, this.formatReceipt(job));
    }

    // Log print
    await prisma.orderPrint.create({
      data: {
        orderId: job.orderId,
        type: job.type,
        copies: 1,
        printerId: printer.id,
        status: 'PRINTED',
      },
    });
  }

  private simulatePrint(job: PrintJob) {
    const receipt = this.formatReceipt(job);
    console.log('\n' + '='.repeat(40));
    console.log(`🖨️ ${job.type} RECEIPT (SIMULATION)`);
    console.log('='.repeat(40));
    console.log(receipt);
    console.log('='.repeat(40) + '\n');
  }

  private formatReceipt(job: PrintJob): string {
    const lines: string[] = [];
    const width = 42;

    lines.push(this.center('QuickServe', width));
    lines.push(this.center('POS System', width));
    lines.push('-'.repeat(width));
    lines.push(this.pad(`Order: ${job.orderNumber}`, width));
    lines.push(this.pad(`Date: ${new Date(job.createdAt).toLocaleString('ar-EG')}`, width));
    lines.push('-'.repeat(width));

    if (job.type === 'KITCHEN') {
      lines.push(this.center('🔴 KITCHEN ORDER 🔴', width));
    } else if (job.type === 'DELIVERY') {
      lines.push(this.center('📦 DELIVERY 📦', width));
      if (job.customerName) lines.push(this.pad(`Customer: ${job.customerName}`, width));
      lines.push(this.pad(`Phone: ${job.customerPhone}`, width));
      if (job.address) lines.push(this.pad(`Address: ${job.address}`, width));
      if (job.areaName) lines.push(this.pad(`Area: ${job.areaName}`, width));
    } else if (job.type === 'WAITING') {
      lines.push(this.center('⏳ WAITING ORDER ⏳', width));
      lines.push(this.pad(`Customer: ${job.customerName || 'N/A'}`, width));
      lines.push(this.pad(`Phone: ${job.customerPhone}`, width));
    } else if (job.type === 'INVOICE') {
      lines.push(this.center('📋 FINAL INVOICE 📋', width));
      if (job.customerName) lines.push(this.pad(`Customer: ${job.customerName}`, width));
      lines.push(this.pad(`Phone: ${job.customerPhone}`, width));
    }

    lines.push('-'.repeat(width));
    
    // Items
    job.items.forEach(item => {
      lines.push(this.pad(`${item.quantity}x ${item.name}`, width));
      lines.push(this.padRight(`${item.price.toFixed(2)} EGP`, width));
      if (item.extras) {
        lines.push(`  + ${item.extras}`);
      }
      if (item.notes) {
        lines.push(`  📝 ${item.notes}`);
      }
    });

    lines.push('-'.repeat(width));
    lines.push(this.padRight(`Total: ${job.total.toFixed(2)} EGP`, width));
    
    if (job.paymentMethod) {
      lines.push(this.pad(`Payment: ${job.paymentMethod}`, width));
    }

    lines.push('='.repeat(width));
    lines.push(this.center('Thank you! / شكراً', width));
    lines.push('');

    return lines.join('\n');
  }

  private center(text: string, width: number): string {
    const padding = Math.max(0, Math.floor((width - text.length) / 2));
    return ' '.repeat(padding) + text;
  }

  private pad(text: string, width: number): string {
    return text.padEnd(width);
  }

  private padRight(text: string, width: number): string {
    return text.padStart(width);
  }

  private async printUSB(address: string | null, content: string) {
    console.log(`🖨️ Printing to USB ${address || 'default'}`);
    console.log(content);
  }

  private async printNetwork(address: string | null, content: string) {
    console.log(`🖨️ Printing to network ${address || 'default'}`);
    console.log(content);
  }
}

export const printSpooler = new PrintSpooler();
export default printSpooler;
