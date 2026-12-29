import { Injectable, BadRequestException, ForbiddenException, NotFoundException, Logger } from '@nestjs/common';
import { ConfigService } from '@nestjs/config';
import { promises as fs } from 'fs';
import * as path from 'path';
import { createHmac, timingSafeEqual } from 'crypto';
import { v4 as uuidv4 } from 'uuid';
import { PrismaService } from '../../common/prisma/prisma.service';

export interface FileUploadPayload {
  originalname: string;
  buffer: Buffer;
  mimetype: string;
  size: number;
}

@Injectable()
export class UploadsService {
  private readonly logger = new Logger(UploadsService.name);

  constructor(private readonly config: ConfigService, private readonly prisma: PrismaService) {}

  private getUploadsRoot(): string {
    const configured =
      this.config.get<string>('UPLOADS_DIR') || process.env.UPLOADS_DIR;
    return configured
      ? path.resolve(configured)
      : path.resolve(process.cwd(), 'uploads');
  }

  private sanitizeSegment(value: string, label: string): string {
    const clean = value?.trim();
    if (!clean || !/^[a-zA-Z0-9._-]+$/.test(clean) || clean.includes('..')) {
      throw new BadRequestException(`Invalid ${label}`);
    }
    return clean;
  }

  async getLocalFilePath(folder: string, filename: string): Promise<string> {
    const safeFolder = this.sanitizeSegment(folder, 'folder');
    const safeFilename = this.sanitizeSegment(filename, 'filename');
    const uploadsRoot = this.getUploadsRoot();
    const fullPath = path.resolve(uploadsRoot, safeFolder, safeFilename);

    if (!fullPath.startsWith(`${uploadsRoot}${path.sep}`)) {
      throw new BadRequestException('Invalid file path');
    }

    try {
      await fs.access(fullPath);
    } catch {
      throw new NotFoundException('File not found');
    }

    return fullPath;
  }

  async uploadFile(
    file: FileUploadPayload,
    folder = 'announcements',
    baseUrl?: string,
  ): Promise<{ url: string; size: number; mimeType: string }> {
    if (!file || !file.buffer) {
      throw new BadRequestException('No file provided');
    }

    const safeFolder = this.sanitizeSegment(folder, 'folder');

    // Determine extension
    const originalExt = file.originalname?.split('.').pop() || 'bin';
    const cleanExt = originalExt.replace(/[^a-zA-Z0-9]/g, '').toLowerCase() || 'bin';
    const fileName = `${Date.now()}_${uuidv4().substring(0, 8)}.${cleanExt}`;
    const uploadsRoot = this.getUploadsRoot();
    const folderPath = path.join(uploadsRoot, safeFolder);
    const fullPath = path.join(folderPath, fileName);

    try {
      await fs.mkdir(folderPath, { recursive: true });
      await fs.writeFile(fullPath, file.buffer);

      const configuredBase =
        this.config.get<string>('PUBLIC_BASE_URL') || process.env.PUBLIC_BASE_URL;
      const apiPrefix =
        (this.config.get<string>('API_PREFIX') || process.env.API_PREFIX || 'v1')
          .replace(/^\/+|\/+$/g, '');
      const resolvedBase = (configuredBase || baseUrl || '').replace(/\/+$/, '');
      const relativeUrl = `/${apiPrefix}/uploads/files/${safeFolder}/${fileName}`;
      const publicUrl = resolvedBase ? `${resolvedBase}${relativeUrl}` : relativeUrl;

      this.logger.log(`Saved file locally at ${fullPath} -> ${publicUrl}`);

      return {
        url: publicUrl,
        size: file.size,
        mimeType: file.mimetype,
      };
    } catch (err: any) {
      this.logger.error(`Error saving file locally: ${err.message}`);
      throw new BadRequestException(err.message || 'File upload failed');
    }
  }

  private getProofSigningSecret(): string {
    return (
      this.config.get<string>('UPLOADS_SIGNING_SECRET') ||
      process.env.UPLOADS_SIGNING_SECRET ||
      this.config.get<string>('JWT_SECRET') ||
      process.env.JWT_SECRET ||
      'silah-sandha-proof-signing-key'
    );
  }

  private resolvePublicBaseUrl(baseUrl?: string): string {
    const configuredBase =
      this.config.get<string>('PUBLIC_BASE_URL') || process.env.PUBLIC_BASE_URL;
    return (configuredBase || baseUrl || '').replace(/\/+$/, '');
  }

  private getApiPrefix(): string {
    return (
      this.config.get<string>('API_PREFIX') ||
      process.env.API_PREFIX ||
      'v1'
    ).replace(/^\/+|\/+$/g, '');
  }

  private signSandhaProof(proofPath: string, expires: number): string {
    return createHmac('sha256', this.getProofSigningSecret())
      .update(`${proofPath}:${expires}`)
      .digest('hex');
  }

  async uploadSandhaProof(
    file: FileUploadPayload,
    masjidId: string,
    userId: string,
    baseUrl?: string,
  ): Promise<{ path: string; signedUrl: string; size: number; mimeType: string }> {
    const enrollment = await this.prisma.sandhaPlanMember.findFirst({
      where: { userId, plan: { masjidId, isActive: true } },
      select: { id: true },
    });
    if (!enrollment) {
      throw new ForbiddenException('Join an active Sandha plan before uploading a payment screenshot.');
    }
    if (!file?.buffer || !['image/jpeg', 'image/png', 'image/webp'].includes(file.mimetype)) {
      throw new BadRequestException('Upload a JPG, PNG, or WEBP payment screenshot.');
    }
    if (file.size > 8 * 1024 * 1024) {
      throw new BadRequestException('Payment screenshot must be 8 MB or smaller.');
    }

    const safeMasjidId = this.sanitizeSegment(masjidId, 'masjidId');
    const safeUserId = this.sanitizeSegment(userId, 'userId');
    const extension =
      file.mimetype === 'image/png'
        ? 'png'
        : file.mimetype === 'image/webp'
          ? 'webp'
          : 'jpg';
    const relativePath = `sandha-proofs/${safeMasjidId}/${safeUserId}/${uuidv4()}.${extension}`;
    const uploadsRoot = this.getUploadsRoot();
    const fullPath = path.resolve(uploadsRoot, relativePath);

    if (!fullPath.startsWith(`${uploadsRoot}${path.sep}`)) {
      throw new BadRequestException('Invalid payment proof path.');
    }

    try {
      await fs.mkdir(path.dirname(fullPath), { recursive: true });
      await fs.writeFile(fullPath, file.buffer);
      this.logger.log(`Saved Sandha proof locally at ${fullPath}`);
    } catch (err: any) {
      this.logger.error(`Error saving Sandha proof locally: ${err.message}`);
      throw new BadRequestException(err.message || 'Payment screenshot upload failed.');
    }

    return {
      path: relativePath,
      signedUrl: await this.createSandhaProofSignedUrl(relativePath, baseUrl),
      size: file.size,
      mimeType: file.mimetype,
    };
  }

  async createSandhaProofSignedUrl(
    proofPath: string,
    baseUrl?: string,
  ): Promise<string> {
    if (!proofPath.startsWith('sandha-proofs/')) {
      throw new BadRequestException('Invalid payment proof path.');
    }
    const expires = Math.floor(Date.now() / 1000) + 3600;
    const sig = this.signSandhaProof(proofPath, expires);
    const apiPrefix = this.getApiPrefix();
    const resolvedBase = this.resolvePublicBaseUrl(baseUrl);
    const query = `path=${encodeURIComponent(proofPath)}&expires=${expires}&sig=${sig}`;
    const relativeUrl = `/${apiPrefix}/uploads/sandha-proof?${query}`;
    return resolvedBase ? `${resolvedBase}${relativeUrl}` : relativeUrl;
  }

  async getVerifiedSandhaProofFilePath(
    proofPath: string,
    expiresRaw: string,
    sig: string,
  ): Promise<string> {
    if (!proofPath || !expiresRaw || !sig) {
      throw new BadRequestException('Missing payment proof signature parameters.');
    }
    if (
      !proofPath.startsWith('sandha-proofs/') ||
      !/^sandha-proofs\/[a-zA-Z0-9-]+\/[a-zA-Z0-9-]+\/[a-zA-Z0-9-]+\.(jpg|png|webp)$/i.test(
        proofPath,
      )
    ) {
      throw new BadRequestException('Invalid payment proof path.');
    }
    const expires = Number(expiresRaw);
    if (!Number.isFinite(expires) || expires < Math.floor(Date.now() / 1000)) {
      throw new ForbiddenException('Payment proof link has expired.');
    }

    const expectedSig = this.signSandhaProof(proofPath, expires);
    const providedBuf = Buffer.from(sig, 'hex');
    const expectedBuf = Buffer.from(expectedSig, 'hex');
    if (
      providedBuf.length !== expectedBuf.length ||
      !timingSafeEqual(providedBuf, expectedBuf)
    ) {
      throw new ForbiddenException('Invalid payment proof link signature.');
    }

    const uploadsRoot = this.getUploadsRoot();
    const fullPath = path.resolve(uploadsRoot, proofPath);
    if (!fullPath.startsWith(`${uploadsRoot}${path.sep}`)) {
      throw new BadRequestException('Invalid payment proof path.');
    }
    try {
      await fs.access(fullPath);
    } catch {
      throw new NotFoundException('Payment proof file not found.');
    }
    return fullPath;
  }
}
