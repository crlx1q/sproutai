import { coreInfo } from './services/core.js';
import express from 'express';
import cors from 'cors';
import path from 'path';
import { fileURLToPath } from 'url';
import { config } from './config.js';
import { connectDb } from './db.js';
import { uploadsDir } from './utils/upload.js';
import { printBanner } from './utils/banner.js';
import authRoutes from './routes/auth.js';
import plantRoutes from './routes/plants.js';
import scanRoutes from './routes/scan.js';
import communityRoutes from './routes/community.js';
import adminRoutes from './routes/admin.js';
import notificationsRoutes from './routes/notifications.js';
import { initPush, getPushStatus } from './services/push.js';
import { startReminderScheduler, getReminderSchedulerStatus, stopReminderScheduler } from './services/scheduler.js';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const publicDir = path.resolve(__dirname, '../public');

export const app = express();
app.use(cors());
app.use(express.json({ limit: '2mb' }));

app.use('/uploads', express.static(uploadsDir, { maxAge: '30d' }));
app.use(express.static(publicDir));

app.get('/api/health', (req, res) => res.json({
  ok: true,
  engine: { name: 'sprout-core', ...coreInfo },
  ts: Date.now(),
  push: getPushStatus(),
  reminders: getReminderSchedulerStatus(),
}));
app.use('/api/auth', authRoutes);
app.use('/api/plants', plantRoutes);
app.use('/api/scan', scanRoutes);
app.use('/api/community', communityRoutes);
app.use('/api/admin', adminRoutes);
app.use('/api/notifications', notificationsRoutes);

app.get('/admin', (req, res) => res.sendFile(path.join(publicDir, 'admin', 'index.html')));

app.use((err, req, res, next) => {
  if (res.headersSent) return next(err);
  if (err?.code === 'LIMIT_FILE_SIZE') return res.status(413).json({ error: 'Максимальный размер фото: 15 МБ' });
  if (err?.type === 'entity.too.large') return res.status(413).json({ error: 'Слишком большой запрос' });
  if (err?.type === 'entity.parse.failed' || err?.name === 'MulterError' || err?.name === 'ValidationError') {
    return res.status(400).json({ error: 'Проверьте формат данных' });
  }
  console.error('[error]', err?.code || err?.name || 'unknown');
  res.status(500).json({ error: 'Внутренняя ошибка сервера' });
});

if (process.argv[1] && fileURLToPath(import.meta.url) === path.resolve(process.argv[1])) connectDb()
  .then(() => {
    initPush();
    startReminderScheduler();
    const server = app.listen(config.port, process.env.HOST || '0.0.0.0', () => printBanner(config.port));
    const shutdown = () => {
      stopReminderScheduler();
      server.close(() => process.exit(0));
      setTimeout(() => process.exit(0), 10000).unref();
    };
    process.once('SIGTERM', shutdown);
    process.once('SIGINT', shutdown);
  })
  .catch((err) => {
    console.error('[db] connection failed:', err.message);
    process.exit(1);
  });
