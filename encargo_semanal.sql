-- =========================================================
-- Caso 1: Bonificación de Trabajadores
-- =========================================================

CREATE OR REPLACE SYNONYM syn_trabajador FOR TRABAJADOR;
CREATE OR REPLACE SYNONYM syn_bono_antiguedad FOR BONO_ANTIGUEDAD;
CREATE OR REPLACE SYNONYM syn_tickets_concierto FOR TICKETS_CONCIERTO;


INSERT INTO DETALLE_BONIFICACIONES_TRABAJADOR (
    NUM,
    RUT,
    NOMBRE_TRABAJADOR,
    SUELDO_BASE,
    NUM_TICKET,
    DIRECCION,
    SISTEMA_SALUD,
    MONTO,
    BONIF_X_TICKET,
    SIMULACION_X_TICKET,
    SIMULACION_ANTIGUEDAD
)
SELECT 
    SEQ_DET_BONIF.NEXTVAL,
    sub.RUT,
    sub.NOMBRE_TRABAJADOR,
    sub.SUELDO_BASE_FMT,
    sub.NUM_TICKET,
    sub.DIRECCION,
    sub.SISTEMA_SALUD,
    sub.MONTO_FMT,
    sub.BONIF_X_TICKET_FMT,
    sub.SIMULACION_X_TICKET_FMT,
    sub.SIMULACION_ANTIGUEDAD_FMT
FROM (
    SELECT 
        TO_CHAR(t.numrut) || '-' || t.dvrut AS RUT,
        INITCAP(t.nombre || ' ' || t.appaterno || ' ' || t.apmaterno) AS NOMBRE_TRABAJADOR,
        
        -- Formato Sueldo Base
        TO_CHAR(t.sueldo_base, '$99G999G999') AS SUELDO_BASE_FMT,
        
        NVL(TO_CHAR(tc.nro_ticket), 'No hay info') AS NUM_TICKET,
        INITCAP(t.direccion) AS DIRECCION,
        i.nombre_isapre AS SISTEMA_SALUD,
        
        -- Formato Monto Ticket (Si es nulo se muestra $0)
        TO_CHAR(NVL(tc.monto_ticket, 0), '$99G999G999') AS MONTO_FMT,
        
        -- Cálculo Bonificación Ticket (Formateado)
        TO_CHAR(CASE 
            WHEN NVL(tc.monto_ticket, 0) <= 50000 THEN 0
            WHEN NVL(tc.monto_ticket, 0) <= 100000 THEN ROUND(tc.monto_ticket * 0.05, 0)
            ELSE ROUND(tc.monto_ticket * 0.07, 0)
        END, '$99G999G999') AS BONIF_X_TICKET_FMT,

        -- Simulación Ticket (Formateado)
        TO_CHAR((t.sueldo_base + 
         CASE 
            WHEN NVL(tc.monto_ticket, 0) <= 50000 THEN 0
            WHEN NVL(tc.monto_ticket, 0) <= 100000 THEN ROUND(tc.monto_ticket * 0.05, 0)
            ELSE ROUND(tc.monto_ticket * 0.07, 0)
         END), '$99G999G999') AS SIMULACION_X_TICKET_FMT,

        -- Simulación Antigüedad (Formateado)
        TO_CHAR(ROUND(t.sueldo_base * (1 + ba.porcentaje), 0), '$99G999G999') AS SIMULACION_ANTIGUEDAD_FMT

    FROM syn_trabajador t
        JOIN ISAPRE i ON t.cod_isapre = i.cod_isapre
        LEFT JOIN syn_tickets_concierto tc ON t.numrut = tc.numrut_t
        JOIN syn_bono_antiguedad ba ON TRUNC(MONTHS_BETWEEN(SYSDATE, t.fecing)/12) 
                                       BETWEEN ba.limite_inferior AND ba.limite_superior
    WHERE 
        i.porc_descto_isapre > 4
        AND TRUNC(MONTHS_BETWEEN(SYSDATE, t.fecnac)/12) < 50
    ORDER BY 
        NVL(tc.monto_ticket, 0) DESC, -- Ordenamos por el número real, no por el texto formateado
        NOMBRE_TRABAJADOR ASC
) sub;

COMMIT;

-- Consultando datos insertados
SELECT *
FROM detalle_bonificaciones_trabajador
ORDER BY monto DESC, nombre_trabajador;

-- =========================================================
-- CASO 2: VISTAS E ÍNDICES (SCRIPT COMPLETO)
-- =========================================================

-- 1. CREACIÓN DE SINÓNIMOS (SEGURIDAD)
-- Se crean alias privados para ocultar los nombres reales de las tablas base
CREATE OR REPLACE SYNONYM syn_bono_escolar FOR BONO_ESCOLAR;
CREATE OR REPLACE SYNONYM syn_tipo_trabajador FOR TIPO_TRABAJADOR;

-- 2. CREACIÓN DE LA VISTA (LOGICA DE NEGOCIO)
-- Genera el reporte de aumentos simulados basado en escolaridad y cargas familiares
CREATE OR REPLACE VIEW V_AUMENTOS_ESTUDIOS AS
SELECT
    -- Formato RUT con puntos (XX.XXX.XXX)
    TRIM(TO_CHAR(t.numrut, '99G999G999')) AS RUT_TRABAJADOR,
    
    -- Nombre formateado tipo Título
    INITCAP(t.nombre || ' ' || t.appaterno || ' ' || t.apmaterno) AS TRABAJADOR,
    
    -- Descripción del estudio
    be.descrip AS DESCRIP,
    
    -- ID escolaridad formateado con 7 dígitos (ceros a la izquierda)
    TO_CHAR(be.id_escolar, '0000000') AS PCT_ESTUDIOS,
    
    -- Sueldo base (Número puro, sin formato moneda en esta columna)
    t.sueldo_base AS SUELDO_ACTUAL,
    
    -- Monto del aumento calculado
    ROUND(t.sueldo_base * be.porc_bono) AS AUMENTO,
    
    -- Sueldo final simulado (Con formato moneda $)
    TO_CHAR(t.sueldo_base + ROUND(t.sueldo_base * be.porc_bono), '$99G999G999') AS SUELDO_AUMENTADO

FROM syn_trabajador t
    JOIN syn_bono_escolar be ON t.id_escolaridad_t = be.id_escolar
    JOIN syn_tipo_trabajador tt ON t.id_categoria_t = tt.id_categoria
WHERE
    -- Condición 1: Ser Cajero
    tt.desc_categoria = 'CAJERO'
    OR
    -- Condición 2: Tener entre 1 y 2 cargas familiares (Subconsulta)
    (SELECT COUNT(*) 
     FROM ASIGNACION_FAMILIAR af 
     WHERE af.numrut_t = t.numrut) BETWEEN 1 AND 2
ORDER BY 
    PCT_ESTUDIOS ASC, 
    TRABAJADOR ASC;

-- 3. CREACIÓN DE ÍNDICES (OPTIMIZACIÓN)
-- Índice B-Tree para búsquedas exactas por apellido materno
-- (Nota: Si ya existe, dará error, pero no afecta lo anterior)
CREATE INDEX IDX_TRABAJADOR_APM 
ON TRABAJADOR(apmaterno);

-- Índice Basado en Función para búsquedas con UPPER (Mayúsculas)
CREATE INDEX IDX_TRABAJADOR_APM_UPPER 
ON TRABAJADOR(UPPER(apmaterno));

-- =========================================================
-- VALIDACIONES FINALES
-- =========================================================

-- A) Consultar la Vista creada (Debe coincidir con Figura 5)
SELECT * FROM V_AUMENTOS_ESTUDIOS;

-- B) Verificar que los índices existen en el diccionario de datos
SELECT index_name, index_type, table_name, uniqueness, status
FROM user_indexes
WHERE table_name = 'TRABAJADOR'
AND index_name IN ('IDX_TRABAJADOR_APM', 'IDX_TRABAJADOR_APM_UPPER');