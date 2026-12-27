import mongoose from 'mongoose';
import bcrypt from 'bcryptjs';
import { config } from './config.js';
import { User } from './models/User.js';

export async function connectDb() {
  await mongoose.connect(config.mongoUri);
  console.log('[db] connected to MongoDB');
  await seedAdmin();
}

async function seedAdmin() {
  // A local instance without admin credentials must never promote an
  // arbitrary account or try to hash a missing password.
  if (!config.adminEmail) return;
  const existing = await User.findOne({ email: config.adminEmail.trim().toLowerCase() });
  if (existing) {
    if (existing.role !== 'admin') {
      existing.role = 'admin';
      await existing.save();
    }
    return;
  }
  if (!config.adminPassword) throw new Error('ADMIN_PASSWORD required to seed a new administrator');
  await User.create({
    email: config.adminEmail,
    passwordHash: await bcrypt.hash(config.adminPassword, 10),
    name: 'Admin',
    role: 'admin',
    plan: 'pro',
  });
  console.log('[db] admin user seeded');
}
