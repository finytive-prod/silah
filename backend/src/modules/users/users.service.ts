import {
  Injectable,
  NotFoundException,
  BadRequestException,
  ConflictException,
  ForbiddenException,
} from '@nestjs/common';
import { Prisma } from '@prisma/client';
import { PrismaService } from '../../common/prisma/prisma.service';
import { UpdateProfileDto, CreateUserDto, AddFamilyMemberDto, UpdateFamilyMemberDto } from './dto/users.dto';

@Injectable()
export class UsersService {
  constructor(private prisma: PrismaService) {}

  async getProfile(userId: string) {
    const user = await this.prisma.user.findUnique({
      where: { id: userId },
      include: {
        memberships: {
          include: { masjid: true },
        },
        masjidAdmins: {
          include: { masjid: true, role: true },
        },
      },
    });
    if (!user) {
      throw new NotFoundException('User not found');
    }
    return user;
  }

  async updateProfile(userId: string, dto: UpdateProfileDto) {
    return this.prisma.user.update({
      where: { id: userId },
      data: dto,
    });
  }

  async createUser(dto: CreateUserDto) {
    const existing = await this.prisma.user.findUnique({ where: { phone: dto.phone } });
    if (existing) {
      throw new BadRequestException('User with this mobile number already exists');
    }

    const userData: any = {
      phone: dto.phone,
      name: dto.name,
      address: dto.address,
      isSuperAdmin: dto.isSuperAdmin || false,
      isOnboarded: true,
      isActive: true,
    };

    return this.prisma.user.create({
      data: userData,
    });
  }

  async listAllUsers(query?: {
    search?: string;
    role?: string;
    associated?: string;
    masjidId?: string;
    page?: number;
    limit?: number;
  }) {
    const page = query?.page || 1;
    const limit = Math.min(100, Math.max(1, query?.limit || 20));
    const skip = (page - 1) * limit;

    const where: any = {};
    if (query?.search) {
      where.OR = [
        { name: { contains: query.search, mode: 'insensitive' } },
        { phone: { contains: query.search } },
      ];
    }

    const roleFilter = query?.role?.trim().toUpperCase();
    if (roleFilter === 'SUPER_ADMIN') {
      where.isSuperAdmin = true;
    } else if (roleFilter === 'ADMIN') {
      where.masjidAdmins = { some: {} };
    } else if (roleFilter === 'MEMBER') {
      where.isSuperAdmin = false;
      where.masjidAdmins = { none: {} };
    }

    const associatedFilter = query?.associated?.trim().toUpperCase();
    const masjidIdFilter = query?.masjidId?.trim();
    if (masjidIdFilter) {
      if (associatedFilter === 'ASSOCIATED') {
        where.memberships = { some: { masjidId: masjidIdFilter, isAssociated: true } };
      } else if (associatedFilter === 'NOT_ASSOCIATED') {
        where.memberships = { some: { masjidId: masjidIdFilter, isAssociated: false } };
      } else {
        where.memberships = { some: { masjidId: masjidIdFilter } };
      }
    } else if (associatedFilter === 'ASSOCIATED') {
      where.memberships = { some: { isAssociated: true } };
    } else if (associatedFilter === 'NOT_ASSOCIATED') {
      where.memberships = { none: { isAssociated: true } };
    }

    const [total, rawItems] = await Promise.all([
      this.prisma.user.count({ where }),
      this.prisma.user.findMany({
        where,
        skip,
        take: limit,
        orderBy: { createdAt: 'desc' },
        include: {
          masjidAdmins: {
            select: {
              id: true,
              masjidId: true,
              role: { select: { name: true } },
            },
          },
          memberships: {
            where: { isAssociated: true },
            select: {
              masjidId: true,
              associationConsentAt: true,
              masjid: { select: { id: true, name: true } },
            },
          },
        },
      }),
    ]);

    const items = rawItems.map((u) => ({
      ...u,
      isMasjidAdmin: u.masjidAdmins.length > 0,
      associatedMasjids: u.memberships
        .filter((m) => m.masjid != null)
        .map((m) => ({
          id: m.masjid.id,
          name: m.masjid.name,
          associationConsentAt: m.associationConsentAt,
        })),
    }));

    return { total, page, limit, items };
  }

  async setUserActive(userId: string, isActive: boolean, adminUserId: string) {
    if (userId === adminUserId && !isActive) {
      throw new BadRequestException('Cannot deactivate your own account');
    }
    const user = await this.prisma.user.findUnique({ where: { id: userId } });
    if (!user) throw new NotFoundException('User not found');
    if (user.isSuperAdmin && !isActive) {
      const activeSuperAdmins = await this.prisma.user.count({ where: { isSuperAdmin: true, isActive: true } });
      if (activeSuperAdmins <= 1) throw new BadRequestException('At least one active Super Admin must remain');
    }
    return this.prisma.user.update({ where: { id: userId }, data: { isActive } });
  }

  async deleteUser(userId: string, adminUserId: string) {
    const user = await this.prisma.user.findUnique({ where: { id: userId } });
    if (!user) {
      throw new NotFoundException('User not found');
    }

    if (userId === adminUserId) {
      throw new BadRequestException('Cannot delete your own Super Admin account');
    }

    return this.prisma.$transaction(async (tx) => {
      // Reassign or cleanup entities authored by this user so foreign keys don't violate
      await tx.masjid.updateMany({ where: { createdBy: userId }, data: { createdBy: adminUserId } });
      await tx.announcement.updateMany({ where: { createdBy: userId }, data: { createdBy: adminUserId } });
      await tx.specialSchedule.updateMany({ where: { createdBy: userId }, data: { createdBy: adminUserId } });
      await tx.sandhaPlan.updateMany({ where: { createdBy: userId }, data: { createdBy: adminUserId } });
      await tx.sandhaPayment.updateMany({ where: { recordedBy: userId }, data: { recordedBy: adminUserId } });
      await tx.sandhaPayment.deleteMany({ where: { userId } });
      await tx.sandhaPlanMember.updateMany({ where: { userId }, data: { userId: null } });
      await tx.prayerTime.updateMany({ where: { updatedBy: userId }, data: { updatedBy: adminUserId } });

      // Delete user relations
      await tx.masjidAdmin.deleteMany({ where: { userId } });
      await tx.membership.deleteMany({ where: { userId } });
      await tx.device.deleteMany({ where: { userId } });
      await tx.notificationPref.deleteMany({ where: { userId } });

      return tx.user.delete({ where: { id: userId } });
    });
  }

  private phoneVariants(rawPhone: string): { normalized: string; raw10: string } {
    const cleaned = rawPhone.trim().replace(/[\s\-()]/g, '');
    const digits = cleaned.replace(/\D/g, '');
    const raw10 = digits.length >= 10 ? digits.slice(-10) : digits;
    const normalized =
      digits.length === 10 && !cleaned.startsWith('+')
        ? `+91${digits}`
        : digits.length === 12 && digits.startsWith('91') && !cleaned.startsWith('+')
          ? `+${digits}`
          : cleaned;
    return { normalized, raw10 };
  }

  async getFamilyInfo(userId: string) {
    const currentUser = await this.prisma.user.findUnique({
      where: { id: userId },
      select: { id: true, phone: true },
    });
    if (!currentUser) {
      throw new NotFoundException('User not found');
    }

    const { normalized, raw10 } = this.phoneVariants(currentUser.phone);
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
        familyHead: {
          select: { id: true, name: true, phone: true, avatarUrl: true },
        },
      },
      orderBy: { createdAt: 'asc' },
    });

    if (memberOf) {
      return {
        role: 'MEMBER' as const,
        canPaySandha: false,
        familyHead: {
          id: memberOf.familyHead.id,
          name: memberOf.familyHead.name,
          phone: memberOf.familyHead.phone,
          avatarUrl: memberOf.familyHead.avatarUrl,
          relationship: memberOf.relationship,
        },
        members: [],
      };
    }

    const members = await this.prisma.familyMember.findMany({
      where: { familyHeadId: userId },
      include: {
        memberUser: {
          select: { id: true, name: true, phone: true, avatarUrl: true },
        },
      },
      orderBy: { createdAt: 'asc' },
    });

    return {
      role: 'HEAD' as const,
      canPaySandha: true,
      familyHead: null,
      members: members.map((m) => ({
        id: m.id,
        name: m.name,
        phone: m.phone,
        relationship: m.relationship,
        isLinkedAccount: !!m.memberUserId,
        memberUser: m.memberUser,
        createdAt: m.createdAt,
      })),
    };
  }

  async addFamilyMember(userId: string, dto: AddFamilyMemberDto) {
    const familyInfo = await this.getFamilyInfo(userId);
    if (familyInfo.role === 'MEMBER') {
      throw new ForbiddenException(
        'Only the family head can add family members.',
      );
    }

    const head = await this.prisma.user.findUnique({
      where: { id: userId },
      select: { id: true, phone: true },
    });
    if (!head) {
      throw new NotFoundException('User not found');
    }

    let normalizedPhone: string | null = null;
    let linkedUserId: string | null = null;

    if (dto.phone && dto.phone.trim().length > 0) {
      const { normalized, raw10 } = this.phoneVariants(dto.phone);
      const headPhone = this.phoneVariants(head.phone);
      if (normalized === headPhone.normalized || (raw10.length === 10 && raw10 === headPhone.raw10)) {
        throw new BadRequestException('You cannot add your own mobile number as a family member.');
      }
      normalizedPhone = normalized;

      const existingInAnyFamily = await this.prisma.familyMember.findFirst({
        where: {
          OR: [
            { phone: normalized },
            ...(raw10.length === 10 ? [{ phone: raw10 }] : []),
          ],
        },
        select: { id: true, familyHeadId: true },
      });
      if (existingInAnyFamily) {
        if (existingInAnyFamily.familyHeadId === userId) {
          throw new ConflictException('A family member with this mobile number is already added.');
        }
        throw new ConflictException('This mobile number is already linked to another family.');
      }

      const linkedUser = await this.prisma.user.findFirst({
        where: {
          OR: [
            { phone: normalized },
            ...(raw10.length === 10 ? [{ phone: raw10 }] : []),
            { phone: dto.phone.trim() },
          ],
        },
        select: { id: true },
      });

      if (linkedUser) {
        const linkedAsHead = await this.prisma.familyMember.findFirst({
          where: { familyHeadId: linkedUser.id },
          select: { id: true },
        });
        if (linkedAsHead) {
          throw new ConflictException(
            'This account is already registered as a family head of another household.',
          );
        }
        linkedUserId = linkedUser.id;
      }
    }

    const created = await this.prisma.familyMember.create({
      data: {
        familyHeadId: userId,
        memberUserId: linkedUserId,
        name: dto.name.trim(),
        phone: normalizedPhone,
        relationship: dto.relationship,
      },
      include: {
        memberUser: {
          select: { id: true, name: true, phone: true, avatarUrl: true },
        },
      },
    });

    return {
      id: created.id,
      name: created.name,
      phone: created.phone,
      relationship: created.relationship,
      isLinkedAccount: !!created.memberUserId,
      memberUser: created.memberUser,
      createdAt: created.createdAt,
    };
  }

  async updateFamilyMember(
    userId: string,
    memberId: string,
    dto: UpdateFamilyMemberDto,
  ) {
    const existing = await this.prisma.familyMember.findFirst({
      where: { id: memberId, familyHeadId: userId },
    });
    if (!existing) {
      throw new NotFoundException('Family member not found.');
    }

    const data: any = {};
    if (dto.name !== undefined) {
      const trimmed = dto.name.trim();
      if (!trimmed) {
        throw new BadRequestException('Name cannot be empty.');
      }
      data.name = trimmed;
    }
    if (dto.relationship !== undefined) {
      data.relationship = dto.relationship;
    }

    if (dto.phone !== undefined) {
      const rawPhone = dto.phone.trim();
      if (rawPhone.length === 0) {
        data.phone = null;
        data.memberUserId = null;
      } else {
        const head = await this.prisma.user.findUnique({
          where: { id: userId },
          select: { phone: true },
        });
        const { normalized, raw10 } = this.phoneVariants(rawPhone);
        if (head) {
          const headPhone = this.phoneVariants(head.phone);
          if (
            normalized === headPhone.normalized ||
            (raw10.length === 10 && raw10 === headPhone.raw10)
          ) {
            throw new BadRequestException(
              'You cannot use your own mobile number for a family member.',
            );
          }
        }

        const conflict = await this.prisma.familyMember.findFirst({
          where: {
            id: { not: memberId },
            OR: [
              { phone: normalized },
              ...(raw10.length === 10 ? [{ phone: raw10 }] : []),
            ],
          },
          select: { id: true, familyHeadId: true },
        });
        if (conflict) {
          if (conflict.familyHeadId === userId) {
            throw new ConflictException(
              'Another family member with this mobile number already exists.',
            );
          }
          throw new ConflictException(
            'This mobile number is already linked to another family.',
          );
        }

        const linkedUser = await this.prisma.user.findFirst({
          where: {
            OR: [
              { phone: normalized },
              ...(raw10.length === 10 ? [{ phone: raw10 }] : []),
              { phone: rawPhone },
            ],
          },
          select: { id: true },
        });

        let linkedUserId: string | null = null;
        if (linkedUser) {
          const linkedAsHead = await this.prisma.familyMember.findFirst({
            where: { familyHeadId: linkedUser.id },
            select: { id: true },
          });
          if (linkedAsHead) {
            throw new ConflictException(
              'This account is already registered as a family head of another household.',
            );
          }
          linkedUserId = linkedUser.id;
        }

        data.phone = normalized;
        data.memberUserId = linkedUserId;
      }
    }

    const updated = await this.prisma.familyMember.update({
      where: { id: memberId },
      data,
      include: {
        memberUser: {
          select: { id: true, name: true, phone: true, avatarUrl: true },
        },
      },
    });

    return {
      id: updated.id,
      name: updated.name,
      phone: updated.phone,
      relationship: updated.relationship,
      isLinkedAccount: !!updated.memberUserId,
      memberUser: updated.memberUser,
      createdAt: updated.createdAt,
    };
  }

  async removeFamilyMember(userId: string, memberId: string) {
    const existing = await this.prisma.familyMember.findFirst({
      where: { id: memberId, familyHeadId: userId },
      select: { id: true },
    });
    if (!existing) {
      throw new NotFoundException('Family member not found.');
    }
    await this.prisma.familyMember.delete({ where: { id: memberId } });
    return { success: true, message: 'Family member removed.' };
  }

  async transferFamilyHead(
    currentHeadId: string,
    targetMemberId: string,
    previousHeadRelationship: string = 'OTHER',
  ) {
    const familyInfo = await this.getFamilyInfo(currentHeadId);
    if (familyInfo.role === 'MEMBER') {
      throw new ForbiddenException('Only the current family head can transfer this role.');
    }

    const targetMember = await this.prisma.familyMember.findFirst({
      where: { id: targetMemberId, familyHeadId: currentHeadId },
    });
    if (!targetMember) {
      throw new NotFoundException('Family member not found in your household.');
    }

    let newHeadUserId = targetMember.memberUserId;
    if (!newHeadUserId && targetMember.phone) {
      const { normalized, raw10 } = this.phoneVariants(targetMember.phone);
      const matchedUser = await this.prisma.user.findFirst({
        where: {
          OR: [
            { phone: normalized },
            ...(raw10.length === 10 ? [{ phone: raw10 }] : []),
            { phone: targetMember.phone },
          ],
        },
        select: { id: true },
      });
      if (matchedUser) {
        newHeadUserId = matchedUser.id;
      }
    }

    if (!newHeadUserId) {
      throw new BadRequestException(
        'This family member must sign up on Silah with their mobile number before becoming the family head.',
      );
    }
    if (newHeadUserId === currentHeadId) {
      throw new BadRequestException('You are already the family head.');
    }

    const currentHeadUser = await this.prisma.user.findUnique({
      where: { id: currentHeadId },
      select: { id: true, name: true, phone: true },
    });
    if (!currentHeadUser) {
      throw new NotFoundException('Current family head user not found.');
    }

    const safeRelationship = previousHeadRelationship as any;

    await this.prisma.$transaction(async (tx) => {
      // Move all other members from current head to the new head.
      await tx.familyMember.updateMany({
        where: {
          familyHeadId: currentHeadId,
          id: { not: targetMember.id },
        },
        data: { familyHeadId: newHeadUserId! },
      });

      // Remove the promoted member's subordinate row.
      await tx.familyMember.delete({ where: { id: targetMember.id } });

      // Record the previous family head as a member under the new family head.
      await tx.familyMember.create({
        data: {
          familyHeadId: newHeadUserId!,
          memberUserId: currentHeadUser.id,
          name: currentHeadUser.name,
          phone: currentHeadUser.phone,
          relationship: safeRelationship,
        },
      });
    });

    return this.getFamilyInfo(currentHeadId);
  }
}
