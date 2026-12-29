import {
  Controller,
  Get,
  Param,
  Post,
  Query,
  Req,
  Res,
  UploadedFile,
  UseInterceptors,
  UseGuards,
  BadRequestException,
  Body,
} from '@nestjs/common';
import type { Request, Response } from 'express';
import { FileInterceptor } from '@nestjs/platform-express';
import { ApiTags, ApiOperation, ApiBearerAuth, ApiConsumes, ApiBody } from '@nestjs/swagger';
import { UploadsService, FileUploadPayload } from './uploads.service';
import { JwtAuthGuard } from '../../common/guards/jwt-auth.guard';
import { CurrentUser } from '../../common/decorators/current-user.decorator';

@ApiTags('Uploads')
@Controller('uploads')
export class UploadsController {
  constructor(private readonly uploadsService: UploadsService) {}

  @Post()
  @UseGuards(JwtAuthGuard)
  @ApiBearerAuth()
  @ApiOperation({ summary: 'Upload an image or audio file for announcements' })
  @ApiConsumes('multipart/form-data')
  @ApiBody({
    schema: {
      type: 'object',
      properties: {
        file: {
          type: 'string',
          format: 'binary',
        },
      },
    },
  })
  @UseInterceptors(
    FileInterceptor('file', {
      limits: {
        fileSize: 25 * 1024 * 1024, // 25 MB max
      },
    }),
  )
  async uploadFile(@UploadedFile() file: FileUploadPayload, @Req() req: Request) {
    if (!file) {
      throw new BadRequestException('File is required');
    }
    const forwardedProto = req.headers['x-forwarded-proto'];
    const protocol = (Array.isArray(forwardedProto) ? forwardedProto[0] : forwardedProto?.split(',')[0])?.trim() || req.protocol || 'http';
    const host = req.get('host');
    const baseUrl = host ? `${protocol}://${host}` : undefined;
    const result = await this.uploadsService.uploadFile(file, 'announcements', baseUrl);
    return result;
  }

  @Get('files/:folder/:filename')
  @ApiOperation({ summary: 'Stream an uploaded announcement image or voice note' })
  async getFile(
    @Param('folder') folder: string,
    @Param('filename') filename: string,
    @Res() res: Response,
  ) {
    const filePath = await this.uploadsService.getLocalFilePath(folder, filename);
    return res.sendFile(filePath);
  }

  @Post('avatar')
  @UseGuards(JwtAuthGuard)
  @ApiBearerAuth()
  @ApiOperation({ summary: 'Upload a profile photo (JPG, PNG, or WEBP, max 5 MB)' })
  @ApiConsumes('multipart/form-data')
  @UseInterceptors(
    FileInterceptor('file', {
      limits: { fileSize: 5 * 1024 * 1024 },
    }),
  )
  async uploadAvatar(
    @UploadedFile() file: FileUploadPayload,
    @Req() req: Request,
  ) {
    if (!file) {
      throw new BadRequestException('File is required');
    }
    if (!['image/jpeg', 'image/png', 'image/webp'].includes(file.mimetype)) {
      throw new BadRequestException('Upload a JPG, PNG, or WEBP profile photo.');
    }
    const forwardedProto = req.headers['x-forwarded-proto'];
    const protocol =
      (Array.isArray(forwardedProto)
        ? forwardedProto[0]
        : forwardedProto?.split(',')[0])?.trim() ||
      req.protocol ||
      'http';
    const host = req.get('host');
    const baseUrl = host ? `${protocol}://${host}` : undefined;
    return this.uploadsService.uploadFile(file, 'avatars', baseUrl);
  }

  @Get('sandha-proof')
  @ApiOperation({ summary: 'Stream a signed private Sandha payment screenshot' })
  async getSandhaProof(
    @Query('path') proofPath: string,
    @Query('expires') expires: string,
    @Query('sig') sig: string,
    @Res() res: Response,
  ) {
    const filePath = await this.uploadsService.getVerifiedSandhaProofFilePath(
      proofPath,
      expires,
      sig,
    );
    return res.sendFile(filePath);
  }

  @Post('sandha-proof')
  @UseGuards(JwtAuthGuard)
  @ApiBearerAuth()
  @ApiOperation({ summary: 'Upload a private Sandha payment screenshot' })
  @ApiConsumes('multipart/form-data')
  @UseInterceptors(
    FileInterceptor('file', {
      limits: { fileSize: 8 * 1024 * 1024 },
    }),
  )
  async uploadSandhaProof(
    @UploadedFile() file: FileUploadPayload,
    @Body('masjidId') masjidId: string,
    @CurrentUser('id') userId: string,
    @Req() req: Request,
  ) {
    if (!file) throw new BadRequestException('File is required');
    if (!masjidId) throw new BadRequestException('Masjid is required');
    const forwardedProto = req.headers['x-forwarded-proto'];
    const protocol =
      (Array.isArray(forwardedProto)
        ? forwardedProto[0]
        : forwardedProto?.split(',')[0])?.trim() ||
      req.protocol ||
      'http';
    const host = req.get('host');
    const baseUrl = host ? `${protocol}://${host}` : undefined;
    const result = await this.uploadsService.uploadSandhaProof(
      file,
      masjidId,
      userId,
      baseUrl,
    );
    return result;
  }
}
