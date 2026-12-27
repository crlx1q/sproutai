import { core } from '../services/core.js';
import { Router } from 'express';
import bcrypt from 'bcryptjs';
import jwt from 'jsonwebtoken';
import { User } from '../models/User.js';
import { config } from '../config.js';
import { requireAuth, signTokens } from '../middleware/auth.js';
import { upload, saveImage } from '../utils/upload.js';

const router = Router();

router.post('/register', async (req, res) => {
  const password = req.body?.password;
  if (typeof password !== 'string' || password.length < 6) {
    return res.status(400).json({ error: 'Пароль минимум 6 символов' });
  }
  let profile;
  try { profile = core('profile', { email: req.body.email, name: req.body.name, register: true }); }
  catch (error) { return res.status(400).json({ error: error.message }); }
  const duplicate = () => res.status(409).json({ error: 'Email уже зарегистрирован' });
  if (await User.findOne({ email: profile.email })) return duplicate();
  let user;
  try {
    user = await User.create({ ...profile, passwordHash: await bcrypt.hash(password, 10) });
  } catch (error) {
    // After concurrent signups the unique index, not findOne, is authoritative.
    if (error?.code === 11000) return duplicate();
    throw error;
  }
  const tokens = signTokens(user);
  res.status(201).json({ user: user.toPublic(), ...tokens });
});

router.post('/login', async (req, res) => {
  const { email, password } = req.body || {};
  const profile = core('profile', { email });
  if (!profile.email || typeof password !== 'string') return res.status(401).json({ error: 'Неверный email или пароль' });
  const user = await User.findOne({ email: profile.email });
  if (!user || !(await bcrypt.compare(password || '', user.passwordHash))) {
    return res.status(401).json({ error: 'Неверный email или пароль' });
  }
  if (user.isBlocked) return res.status(403).json({ error: 'Аккаунт заблокирован' });
  const tokens = signTokens(user);
  res.json({ user: user.toPublic(), ...tokens });
});

router.post('/refresh', async (req, res) => {
  const { refreshToken } = req.body || {};
  if (!refreshToken) return res.status(400).json({ error: 'Нужен refreshToken' });
  const invalid = () => res.status(401).json({ error: 'Недействительный токен' });
  let payload;
  try {
    payload = jwt.verify(refreshToken, config.jwtRefreshSecret, { algorithms: ['HS256'] });
    if (typeof payload?.sub !== 'string' || !/^[a-f0-9]{24}$/i.test(payload.sub)) return invalid();
  } catch { return invalid(); }
  // Never report database unavailability as invalid credentials: clients
  // intentionally discard credentials for a genuine 401.
  let user;
  try { user = await User.findById(payload.sub); }
  catch { return res.status(503).json({ error: 'Сервис временно недоступен. Повторите позже.' }); }
  if (!user || user.isBlocked) return invalid();
  res.json({ user: user.toPublic(), ...signTokens(user) });
});

router.get('/me', requireAuth, async (req, res) => {
  res.json({ user: req.user.toPublic() });
});

router.patch('/me', requireAuth, upload.single('avatar'), async (req, res) => {
  const { name } = req.body || {};
  if (name !== undefined) {
    if (typeof name !== 'string' || !name.trim() || name.trim().length > 100) {
      return res.status(400).json({ error: 'Укажите имя до 100 символов' });
    }
    req.user.name = name.trim();
  }
  if (req.file) req.user.avatarUrl = await saveImage(req.file.buffer, { maxSize: 512 });
  await req.user.save();
  res.json({ user: req.user.toPublic() });
});

export default router;
