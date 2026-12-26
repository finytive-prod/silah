import { Controller, Get, Put, Post, Delete, Patch, Body, Param, Query, UseGuards } from '@nestjs/common';
import { ApiTags, ApiOperation, ApiBearerAuth, ApiQuery } from '@nestjs/swagger';
import { UsersService } from './users.service';
import { UpdateProfileDto, CreateUserDto, AddFamilyMemberDto, UpdateFamilyMemberDto, TransferFamilyHeadDto } from './dto/users.dto';
import { JwtAuthGuard } from '../../common/guards/jwt-auth.guard';
import { RolesGuard } from '../../common/guards/roles.guard';
import { CurrentUser } from '../../common/decorators/current-user.decorator';
import { Roles } from '../../common/decorators/roles.decorator';

@ApiTags('Users')
@Controller('users')
@UseGuards(JwtAuthGuard)
@ApiBearerAuth()
export class UsersController {
  constructor(private readonly usersService: UsersService) {}

  @Get('profile')
  @ApiOperation({ summary: 'Get current user profile' })
  async getProfile(@CurrentUser('id') userId: string) {
    return this.usersService.getProfile(userId);
  }

  @Put('profile')
  @ApiOperation({ summary: 'Update user profile (Name, Language preference, Avatar)' })
  async updateProfile(@CurrentUser('id') userId: string, @Body() dto: UpdateProfileDto) {
    return this.usersService.updateProfile(userId, dto);
  }

  @Get('family')
  @ApiOperation({ summary: 'Get current user household role (HEAD or MEMBER) and family members' })
  async getFamilyInfo(@CurrentUser('id') userId: string) {
    return this.usersService.getFamilyInfo(userId);
  }

  @Post('family')
  @ApiOperation({ summary: 'Add a family member with relationship (Family Head only)' })
  async addFamilyMember(@CurrentUser('id') userId: string, @Body() dto: AddFamilyMemberDto) {
    return this.usersService.addFamilyMember(userId, dto);
  }

  @Post('family/transfer-head')
  @ApiOperation({ summary: 'Transfer Family Head role to another linked family member' })
  async transferFamilyHead(
    @CurrentUser('id') userId: string,
    @Body() dto: TransferFamilyHeadDto,
  ) {
    return this.usersService.transferFamilyHead(
      userId,
      dto.memberId,
      dto.previousHeadRelationship,
    );
  }

  @Put('family/:memberId')
  @ApiOperation({ summary: 'Edit a family member (Family Head only)' })
  async updateFamilyMember(
    @CurrentUser('id') userId: string,
    @Param('memberId') memberId: string,
    @Body() dto: UpdateFamilyMemberDto,
  ) {
    return this.usersService.updateFamilyMember(userId, memberId, dto);
  }

  @Delete('family/:memberId')
  @ApiOperation({ summary: 'Remove a family member (Family Head only)' })
  async removeFamilyMember(@CurrentUser('id') userId: string, @Param('memberId') memberId: string) {
    return this.usersService.removeFamilyMember(userId, memberId);
  }

  @Post()
  @UseGuards(RolesGuard)
  @Roles('SUPER_ADMIN')
  @ApiOperation({ summary: 'Add a new user (Super Admin only)' })
  async createUser(@Body() dto: CreateUserDto) {
    return this.usersService.createUser(dto);
  }

  @Get()
  @UseGuards(RolesGuard)
  @Roles('SUPER_ADMIN')
  @ApiOperation({ summary: 'List all registered users (Super Admin only)' })
  @ApiQuery({ name: 'search', required: false })
  @ApiQuery({ name: 'role', required: false, enum: ['ALL', 'SUPER_ADMIN', 'ADMIN', 'MEMBER'] })
  @ApiQuery({ name: 'associated', required: false, enum: ['ALL', 'ASSOCIATED', 'NOT_ASSOCIATED'] })
  @ApiQuery({ name: 'masjidId', required: false })
  @ApiQuery({ name: 'page', required: false })
  @ApiQuery({ name: 'limit', required: false })
  async listUsers(
    @Query('search') search?: string,
    @Query('role') role?: string,
    @Query('associated') associated?: string,
    @Query('masjidId') masjidId?: string,
    @Query('page') page?: number,
    @Query('limit') limit?: number,
  ) {
    return this.usersService.listAllUsers({
      search,
      role,
      associated,
      masjidId,
      page: Number(page),
      limit: Number(limit),
    });
  }

  @Patch(':id/status')
  @UseGuards(RolesGuard)
  @Roles('SUPER_ADMIN')
  @ApiOperation({ summary: 'Super Admin: Activate or deactivate a user account' })
  async setUserStatus(
    @CurrentUser('id') adminUserId: string,
    @Param('id') id: string,
    @Body('isActive') isActive: boolean,
  ) {
    return this.usersService.setUserActive(id, isActive, adminUserId);
  }

  @Delete(':id')
  @UseGuards(RolesGuard)
  @Roles('SUPER_ADMIN')
  @ApiOperation({ summary: 'Super Admin: Delete a user' })
  async deleteUser(@CurrentUser('id') adminUserId: string, @Param('id') id: string) {
    return this.usersService.deleteUser(id, adminUserId);
  }
}
