import { IsOptional, IsString, IsEnum, IsNotEmpty, IsBoolean, Matches } from 'class-validator';
import { ApiProperty, ApiPropertyOptional } from '@nestjs/swagger';
import { FamilyRelationship, Language } from '@prisma/client';

export class CreateUserDto {
  @ApiProperty({ example: '+919876543210' })
  @IsNotEmpty()
  @IsString()
  phone: string;

  @ApiProperty({ example: 'Ahmed' })
  @IsNotEmpty()
  @IsString()
  name: string;

  @ApiPropertyOptional({ example: 'Chennai' })
  @IsOptional()
  @IsString()
  address?: string;

  @ApiPropertyOptional({ example: false })
  @IsOptional()
  @IsBoolean()
  isSuperAdmin?: boolean;
}

export class UpdateProfileDto {
  @ApiPropertyOptional({ example: 'Janab Abdul Rahman' })
  @IsOptional()
  @IsString()
  name?: string;

  @ApiPropertyOptional({ example: '12 Anna Salai, Chennai' })
  @IsOptional()
  @IsString()
  address?: string;

  @ApiPropertyOptional({ enum: Language, example: 'ta' })
  @IsOptional()
  @IsEnum(Language)
  language?: Language;

  @ApiPropertyOptional({ example: 'https://cdn.masjidapp.com/avatars/user.jpg' })
  @IsOptional()
  @IsString()
  avatarUrl?: string;
}

export class AddFamilyMemberDto {
  @ApiProperty({ example: 'Ayesha Begum' })
  @IsNotEmpty()
  @IsString()
  name: string;

  @ApiProperty({ enum: FamilyRelationship, example: FamilyRelationship.SPOUSE })
  @IsNotEmpty()
  @IsEnum(FamilyRelationship)
  relationship: FamilyRelationship;

  @ApiPropertyOptional({
    example: '9876543210',
    description: 'Optional 10-digit mobile number or E.164 number to link their Silah account',
  })
  @IsOptional()
  @IsString()
  @Matches(/^(\+?[1-9]\d{6,14}|\d{10})$/, {
    message: 'Phone must be a valid 10-digit number or international format (e.g. 9876543210 or +919876543210)',
  })
  phone?: string;
}

export class UpdateFamilyMemberDto {
  @ApiPropertyOptional({ example: 'Ayesha Begum' })
  @IsOptional()
  @IsString()
  name?: string;

  @ApiPropertyOptional({ enum: FamilyRelationship, example: FamilyRelationship.SPOUSE })
  @IsOptional()
  @IsEnum(FamilyRelationship)
  relationship?: FamilyRelationship;

  @ApiPropertyOptional({
    example: '9876543210',
    description: 'Optional 10-digit mobile number or E.164 number; pass empty string to clear',
  })
  @IsOptional()
  @IsString()
  @Matches(/^$|^(\+?[1-9]\d{6,14}|\d{10})$/, {
    message: 'Phone must be a valid 10-digit number or international format (e.g. 9876543210 or +919876543210)',
  })
  phone?: string;
}

export class TransferFamilyHeadDto {
  @ApiProperty({ example: 'uuid-of-family-member', description: 'FamilyMember ID to promote as the new Family Head' })
  @IsNotEmpty()
  @IsString()
  memberId: string;

  @ApiPropertyOptional({
    enum: FamilyRelationship,
    example: FamilyRelationship.OTHER,
    description: 'Relationship label for the previous family head under the new family head',
  })
  @IsOptional()
  @IsEnum(FamilyRelationship)
  previousHeadRelationship?: FamilyRelationship;
}
