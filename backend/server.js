require('dotenv').config();
const express = require('express');
const cors = require('cors');
const serverlessExpress = require('@vendia/serverless-express');
const sequelize = require('./db');
const tasksRouter = require('./routes/tasks');

const app = express();
app.use(cors());
app.use(express.json());

// GET /api/health - liveness + DB connectivity check
app.get('/api/health', async (req, res) => {
  try {
    await sequelize.authenticate();
    res.json({ status: 'ok', database: 'connected' });
  } catch (err) {
    res.status(503).json({ status: 'error', database: 'disconnected' });
  }
});

// Create tables once per Lambda container; replaces the sequelize.sync()
// that ran at startup before the Lambda conversion.
let dbReady = null;
app.use('/api/tasks', async (req, res, next) => {
  try {
    dbReady = dbReady || sequelize.sync();
    await dbReady;
    next();
  } catch (err) {
    dbReady = null; // don't cache a failed attempt
    res.status(500).json({ error: err.message });
  }
}, tasksRouter);

// Lambda entry point - wraps the Express app. No app.listen, no port.
exports.handler = serverlessExpress({ app });
