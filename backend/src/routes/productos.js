'use strict';

const express = require('express');
const router = express.Router();
const { listar, stats, obtener, obtenerLotes, crear, actualizar, eliminar } = require('../controllers/productosController');
const { auth, requireRol } = require('../middleware/authMiddleware');

router.use(auth);

router.get('/stats', stats);

router.get('/', listar);
router.get('/:id', obtener);
router.get('/:id/lotes', obtenerLotes);

router.post('/', requireRol('ADMIN'), crear);
router.put('/:id', requireRol('ADMIN'), actualizar);
router.patch('/:id', requireRol('ADMIN'), actualizar);
router.delete('/:id', requireRol('ADMIN'), eliminar);

module.exports = router;
