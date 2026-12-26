import {
  BadRequestException,
  ConflictException,
  ForbiddenException,
  Injectable,
  NotFoundException,
} from '@nestjs/common';
import { PaymentStatus } from '@prisma/client';
import { PrismaService } from '../../common/prisma/prisma.service';
import { UploadsService } from '../uploads/uploads.service';
import {
  CreateSandhaPlanDto,
  EnrollMemberDto,
  RecordPaymentDto,
  SubmitPaymentProofDto,
  SubmitUpiPaymentDto,
} from './dto/sandha.dto';

@Injectable()
export class SandhaService {
  constructor(
    private prisma: PrismaService,
    private uploads: UploadsService,
  ) {}

  async getPlans(masjidId: string) {
    return this.prisma.sandhaPlan.findMany({
      where: { masjidId, isActive: true },
      include: { _count: { select: { members: true, payments: true } } },
      orderBy: { createdAt: 'asc' },
    });
  }

  async createPlan(masjidId: string, userId: string, dto: CreateSandhaPlanDto) {
    return this.prisma.sandhaPlan.create({
      data: { ...dto, masjidId, createdBy: userId },
    });
  }

  async updatePlan(
    masjidId: string,
    planId: string,
    dto: CreateSandhaPlanDto,
  ) {
    const plan = await this.prisma.sandhaPlan.findFirst({
      where: { id: planId, masjidId },
      select: { id: true },
    });
    if (!plan) throw new NotFoundException('Sandha plan not found');
    return this.prisma.sandhaPlan.update({ where: { id: planId }, data: dto });
  }

  async enrollMember(planId: string, dto: EnrollMemberDto) {
    const existingUser = await this.prisma.user.findUnique({
      where: { phone: dto.phone },
    });
    return this.prisma.sandhaPlanMember.upsert({
      where: { idx_sandha_plan_members_unique: { planId, phone: dto.phone } },
      update: {
        name: dto.name,
        ...(existingUser
          ? { userId: existingUser.id, autoLinked: true, linkedAt: new Date() }
          : {}),
      },
      create: {
        planId,
        phone: dto.phone,
        name: dto.name,
        userId: existingUser?.id || null,
        autoLinked: !!existingUser,
        linkedAt: existingUser ? new Date() : null,
      },
      include: { user: { select: { id: true, name: true, phone: true, avatarUrl: true } } },
    });
  }

  async getMembers(masjidId: string, planId?: string, month?: string) {
    const plans = await this.prisma.sandhaPlan.findMany({
      where: { masjidId, ...(planId ? { id: planId } : { isActive: true }) },
      select: { id: true, name: true, amount: true },
    });
    const planIds = plans.map((p) => p.id);
    if (planIds.length === 0) return [];

    let periodStart: Date | undefined;
    let periodNext: Date | undefined;
    if (month && /^\d{4}-(0[1-9]|1[0-2])$/.test(month)) {
      const { start, next } = this.monthWindow(month);
      periodStart = start;
      periodNext = next;
    }

    const members = await this.prisma.sandhaPlanMember.findMany({
      where: { planId: { in: planIds } },
      include: {
        plan: {
          select: {
            id: true,
            name: true,
            amount: true,
            upiId: true,
            payeeName: true,
          },
        },
        user: {
          select: {
            id: true,
            name: true,
            phone: true,
            avatarUrl: true,
          },
        },
        payments: {
          where: periodStart && periodNext
            ? { periodStart: { gte: periodStart, lt: periodNext } }
            : undefined,
          orderBy: { paidAt: 'desc' },
          take: periodStart && periodNext ? undefined : 5,
          select: {
            id: true,
            amount: true,
            status: true,
            method: true,
            paidAt: true,
            receiptNumber: true,
            periodStart: true,
            proofPath: true,
          },
        },
      },
      orderBy: { name: 'asc' },
    });

    return members.map((m) => {
      const planAmount = Number(m.plan.amount);
      const paidSum = m.payments
        .filter((p) => p.status === PaymentStatus.PAID || p.status === PaymentStatus.PARTIAL)
        .reduce((sum, p) => sum + Number(p.amount), 0);
      const pendingSum = m.payments
        .filter((p) => p.status === PaymentStatus.PENDING)
        .reduce((sum, p) => sum + Number(p.amount), 0);

      let status = 'UNPAID';
      if (paidSum >= planAmount && planAmount > 0) {
        status = 'PAID';
      } else if (paidSum > 0) {
        status = 'PARTIAL';
      } else if (pendingSum > 0) {
        status = 'PENDING_APPROVAL';

      }

      return {
        id: m.id,
        planId: m.planId,
        userId: m.userId,
        phone: m.phone,
        name: m.name,
        autoLinked: m.autoLinked,
        linkedAt: m.linkedAt,
        createdAt: m.createdAt,
        plan: m.plan,
        user: m.user,
        paidSum,
        pendingSum,
        balance: Math.max(0, planAmount - paidSum),
        monthStatus: status,
        payments: m.payments,
      };
    });
  }

  async removeMember(masjidId: string, memberId: string) {
    const member = await this.prisma.sandhaPlanMember.findFirst({
      where: { id: memberId, plan: { masjidId } },
    });
    if (!member) throw new NotFoundException('Member not found in sandha plan');
    return this.prisma.sandhaPlanMember.delete({
      where: { id: memberId },
    });
  }

  async recordPayment(masjidId: string, userId: string, dto: RecordPaymentDto) {
    const member = await this.prisma.sandhaPlanMember.findFirst({
      where: { id: dto.planMemberId, plan: { masjidId } },
      include: { plan: true },
    });
    if (!member) throw new NotFoundException('Plan member not found');
    this.assertValidPeriod(dto.periodStart, dto.periodEnd);
    if (dto.amount <= 0) throw new BadRequestException('Payment amount must be greater than zero.');
    return this.prisma.sandhaPayment.create({
      data: {
        planId: member.planId,
        planMemberId: member.id,
        userId: member.userId,
        amount: dto.amount,
        method: dto.method || 'CASH',
        receiptNumber: dto.receiptNumber,
        periodStart: new Date(`${dto.periodStart}T00:00:00.000Z`),
        periodEnd: new Date(`${dto.periodEnd}T00:00:00.000Z`),
        notes: dto.notes,
        recordedBy: userId,
        paidAt: new Date(),
        status: PaymentStatus.PAID,
      },
    });
  }

  async submitPaymentProof(
    masjidId: string,
    userId: string,
    dto: SubmitPaymentProofDto,
  ) {
    await this.assertCanPaySandhaAsFamilyHead(userId);
    await this.assertMasjidAssociationConsent(masjidId, userId);
    const member = await this.prisma.sandhaPlanMember.findFirst({
      where: { id: dto.planMemberId, userId, plan: { masjidId, isActive: true } },
      include: { plan: true },
    });
    if (!member) throw new ForbiddenException('This Sandha plan is not linked to your account.');
    const expectedProofPath = new RegExp(
      `^sandha-proofs/${this.escapeRegExp(masjidId)}/${this.escapeRegExp(userId)}/[0-9a-f-]{36}\\.(jpg|png|webp)$`,
      'i',
    );
    if (!expectedProofPath.test(dto.proofPath)) {
      throw new ForbiddenException('This receipt upload does not belong to your account.');
    }
    this.assertValidPeriod(dto.periodStart, dto.periodEnd);
    if (dto.amount <= 0) throw new BadRequestException('Payment amount must be greater than zero.');

    const periodStart = new Date(`${dto.periodStart}T00:00:00.000Z`);
    const periodEnd = new Date(`${dto.periodEnd}T00:00:00.000Z`);
    const [pending, paid] = await Promise.all([
      this.prisma.sandhaPayment.findFirst({
        where: {
          planMemberId: member.id,
          periodStart,
          status: PaymentStatus.PENDING,
        },
        select: { id: true },
      }),
      this.prisma.sandhaPayment.aggregate({
        where: {
          planMemberId: member.id,
          periodStart,
          status: { in: [PaymentStatus.PAID, PaymentStatus.PARTIAL] },
        },
        _sum: { amount: true },
      }),
    ]);
    if (pending) {
      throw new ConflictException('A payment receipt for this month is already waiting for review.');
    }
    const balance = Number(member.plan.amount) - Number(paid._sum.amount ?? 0);
    if (dto.amount > balance + 0.009) {
      throw new BadRequestException(`Amount exceeds the remaining Sandha balance of ₹${Math.max(balance, 0).toFixed(2)}.`);
    }

    return this.prisma.sandhaPayment.create({
      data: {
        planId: member.planId,
        planMemberId: member.id,
        userId,
        amount: dto.amount,
        method: 'UPI',
        status: PaymentStatus.PENDING,
        receiptNumber: dto.receiptNumber,
        proofPath: dto.proofPath,
        periodStart,
        periodEnd,
        recordedBy: userId,
        paidAt: new Date(),
      },
    });
  }

  async submitUpiPayment(
    masjidId: string,
    userId: string,
    dto: SubmitUpiPaymentDto,
  ) {
    await this.assertCanPaySandhaAsFamilyHead(userId);
    await this.assertMasjidAssociationConsent(masjidId, userId);
    const member = await this.prisma.sandhaPlanMember.findFirst({
      where: { id: dto.planMemberId, userId, plan: { masjidId, isActive: true } },
      include: { plan: true },
    });
    if (!member) {
      throw new ForbiddenException('This Sandha plan is not linked to your account.');
    }
    this.assertValidPeriod(dto.periodStart, dto.periodEnd);
    if (dto.amount <= 0) {
      throw new BadRequestException('Payment amount must be greater than zero.');
    }

    const periodStart = new Date(`${dto.periodStart}T00:00:00.000Z`);
    const periodEnd = new Date(`${dto.periodEnd}T00:00:00.000Z`);
    const [pending, paid] = await Promise.all([
      this.prisma.sandhaPayment.findFirst({
        where: {
          planMemberId: member.id,
          periodStart,
          status: PaymentStatus.PENDING,
        },
        select: { id: true },
      }),
      this.prisma.sandhaPayment.aggregate({
        where: {
          planMemberId: member.id,
          periodStart,
          status: { in: [PaymentStatus.PAID, PaymentStatus.PARTIAL] },
        },
        _sum: { amount: true },
      }),
    ]);
    if (pending) {
      throw new ConflictException(
        'A payment for this month is already waiting for admin review.',
      );
    }
    const balance = Number(member.plan.amount) - Number(paid._sum.amount ?? 0);
    if (dto.amount > balance + 0.009) {
      throw new BadRequestException(
        `Amount exceeds the remaining Sandha balance of ₹${Math.max(balance, 0).toFixed(2)}.`,
      );
    }

    const receiptCandidate = (
      dto.txnId?.trim() ||
      dto.approvalRefNo?.trim() ||
      dto.txnRef.trim()
    ).slice(0, 50);

    const noteParts = [
      `UPI intent (${dto.upiStatus})`,
      dto.appName?.trim() ? `App: ${dto.appName.trim()}` : '',
      dto.txnRef?.trim() ? `Ref: ${dto.txnRef.trim()}` : '',
      dto.txnId?.trim() ? `Txn ID: ${dto.txnId.trim()}` : '',
      dto.approvalRefNo?.trim() ? `Approval: ${dto.approvalRefNo.trim()}` : '',
      dto.responseCode?.trim() ? `Code: ${dto.responseCode.trim()}` : '',
    ].filter(Boolean);

    return this.prisma.sandhaPayment.create({
      data: {
        planId: member.planId,
        planMemberId: member.id,
        userId,
        amount: dto.amount,
        method: 'UPI',
        status: PaymentStatus.PENDING,
        receiptNumber: receiptCandidate,
        notes: noteParts.join(' · '),
        periodStart,
        periodEnd,
        recordedBy: userId,
        paidAt: new Date(),
      },
    });
  }

  async reviewPayment(
    masjidId: string,
    paymentId: string,
    reviewerId: string,
    decision: 'APPROVE' | 'REJECT',
    notes?: string,
  ) {
    const payment = await this.prisma.sandhaPayment.findFirst({
      where: { id: paymentId, plan: { masjidId } },
      select: { id: true, status: true, notes: true },
    });
    if (!payment) throw new NotFoundException('Sandha payment not found');
    if (payment.status !== PaymentStatus.PENDING) {
      throw new ConflictException('Only a pending receipt can be reviewed.');
    }
    return this.prisma.sandhaPayment.update({
      where: { id: paymentId },
      data: {
        status: decision === 'APPROVE' ? PaymentStatus.PAID : PaymentStatus.REJECTED,
        verifiedAt: new Date(),
        verifiedBy: reviewerId,
        notes: notes?.trim() || payment.notes,
      },
    });
  }

  async getAdminMonthHistory(
    masjidId: string,
    month: string,
    status = 'ALL',
    page = 1,
    limit = 20,
  ) {
    const { start, next, end } = this.monthWindow(month);
    const currentPage = Math.max(1, Math.floor(page || 1));
    const pageSize = Math.min(50, Math.max(1, Math.floor(limit || 20)));
    const paymentStatuses = ['PAID', 'PARTIAL', 'PENDING', 'REJECTED', 'WAIVED'];
    if (status !== 'ALL' && !paymentStatuses.includes(status)) {
      throw new BadRequestException('Invalid Sandha payment status.');
    }
    const where = {
      plan: { masjidId },
      periodStart: { gte: start, lt: next },
      ...(status === 'ALL' ? {} : { status: status as PaymentStatus }),
    };
    const [total, payments, plans, collected, pendingProofs] = await Promise.all([
      this.prisma.sandhaPayment.count({ where }),
      this.prisma.sandhaPayment.findMany({
        where,
        orderBy: [{ paidAt: 'desc' }, { id: 'desc' }],
        skip: (currentPage - 1) * pageSize,
        take: pageSize,
        include: {
          plan: { select: { id: true, name: true, amount: true, upiId: true, payeeName: true } },
          planMember: {
            select: {
              id: true,
              name: true,
              phone: true,
              user: { select: { id: true, name: true, phone: true, avatarUrl: true } },
            },
          },
          verifier: { select: { id: true, name: true } },
        },
      }),
      this.prisma.sandhaPlan.findMany({
        where: { masjidId, isActive: true },
        select: { amount: true, _count: { select: { members: true } } },
      }),
      this.prisma.sandhaPayment.aggregate({
        where: {
          plan: { masjidId },
          periodStart: { gte: start, lt: next },
          status: { in: [PaymentStatus.PAID, PaymentStatus.PARTIAL] },
        },
        _sum: { amount: true },
      }),
      this.prisma.sandhaPayment.aggregate({
        where: {
          plan: { masjidId },
          periodStart: { gte: start, lt: next },
          status: PaymentStatus.PENDING,
        },
        _sum: { amount: true },
        _count: { id: true },
      }),
    ]);
    const expected = plans.reduce(
      (sum, plan) => sum + Number(plan.amount) * plan._count.members,
      0,
    );
    const items = await Promise.all(payments.map(async (payment) => ({
      ...payment,
      proofUrl: payment.proofPath
        ? await this.uploads.createSandhaProofSignedUrl(payment.proofPath)
        : null,
      proofPath: undefined,
    })));
    return {
      items,
      page: currentPage,
      limit: pageSize,
      total,
      hasMore: currentPage * pageSize < total,
      summary: {
        month,
        expected,
        collected: Number(collected._sum.amount ?? 0),
        pendingBalance: Math.max(expected - Number(collected._sum.amount ?? 0), 0),
        pendingProofAmount: Number(pendingProofs._sum.amount ?? 0),
        pendingProofCount: pendingProofs._count.id,
      },
    };
  }

  async getUserSandhaStatus(userId: string, masjidId: string) {
    const enrollments = await this.prisma.sandhaPlanMember.findMany({
      where: { userId, plan: { masjidId } },
      include: {
        plan: { include: { masjid: { select: { id: true, name: true, nameTa: true } } } },
        payments: { orderBy: [{ paidAt: 'desc' }, { id: 'desc' }] },
      },
    });
    return Promise.all(enrollments.map(async (enrollment) => ({
      ...enrollment,
      payments: await Promise.all(enrollment.payments.map(async (payment) => ({
        ...payment,
        proofUrl: payment.proofPath
          ? await this.uploads.createSandhaProofSignedUrl(payment.proofPath)
          : null,
        proofPath: undefined,
      }))),
    })));
  }

  private assertValidPeriod(startText: string, endText: string) {
    if (!/^\d{4}-\d{2}-01$/.test(startText)) {
      throw new BadRequestException('Sandha period must start on the first day of the month.');
    }
    const start = new Date(`${startText}T00:00:00.000Z`);
    const nextMonth = new Date(Date.UTC(start.getUTCFullYear(), start.getUTCMonth() + 1, 1));
    const expectedEnd = new Date(nextMonth.getTime() - 86400000).toISOString().slice(0, 10);
    if (Number.isNaN(start.getTime()) || endText !== expectedEnd) {
      throw new BadRequestException('Sandha period must cover a complete calendar month.');
    }
  }

  private monthWindow(month: string) {
    if (!/^\d{4}-(0[1-9]|1[0-2])$/.test(month)) {
      throw new BadRequestException('Month must use YYYY-MM format.');
    }
    const [year, monthNumber] = month.split('-').map(Number);
    const start = new Date(Date.UTC(year, monthNumber - 1, 1));
    const next = new Date(Date.UTC(year, monthNumber, 1));
    const end = new Date(next.getTime() - 86400000);
    return { start, next, end };
  }

  private escapeRegExp(value: string) {
    return value.replace(/[.*+?^${}()|[\]\\]/g, '\\$&');
  }

  private async assertMasjidAssociationConsent(masjidId: string, userId: string) {
    const membership = await this.prisma.membership.findUnique({
      where: {
        idx_memberships_unique: {
          userId,
          masjidId,
        },
      },
      select: { isAssociated: true },
    });
    if (!membership || !membership.isAssociated) {
      throw new ForbiddenException(
        'Please confirm your association with this masjid before paying Sandha.',
      );
    }
  }

  private async assertCanPaySandhaAsFamilyHead(userId: string) {
    const user = await this.prisma.user.findUnique({
      where: { id: userId },
      select: { id: true, phone: true },
    });
    if (!user) return;

    const cleaned = user.phone.trim().replace(/[\s\-()]/g, '');
    const digits = cleaned.replace(/\D/g, '');
    const raw10 = digits.length >= 10 ? digits.slice(-10) : digits;
    const normalized =
      digits.length === 10 && !cleaned.startsWith('+')
        ? `+91${digits}`
        : digits.length === 12 && digits.startsWith('91') && !cleaned.startsWith('+')
          ? `+${digits}`
          : cleaned;

    const memberOf = await this.prisma.familyMember.findFirst({
      where: {
        NOT: { familyHeadId: userId },
        OR: [
          { memberUserId: userId },
          { phone: normalized },
          ...(raw10.length === 10 ? [{ phone: raw10 }] : []),
        ],
      },
      include: {
        familyHead: { select: { name: true } },
      },
    });

    if (memberOf) {
      throw new ForbiddenException(
        `Only the family head (${memberOf.familyHead.name}) can pay Sandha. Family members do not pay separately.`,
      );
    }
  }
}
