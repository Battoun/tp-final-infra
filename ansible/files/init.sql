-- Jeu de données de test StockFlow (exécuté une seule fois, par database.yml)
CREATE TABLE warehouses (
    id SERIAL PRIMARY KEY,
    name VARCHAR(100) UNIQUE NOT NULL,
    city VARCHAR(100)
);

CREATE TABLE products (
    id SERIAL PRIMARY KEY,
    name VARCHAR(100) NOT NULL,
    reference VARCHAR(50) UNIQUE NOT NULL
);

CREATE TABLE stock (
    product_id INTEGER REFERENCES products(id),
    warehouse_id INTEGER REFERENCES warehouses(id),
    quantity INTEGER NOT NULL DEFAULT 0,
    PRIMARY KEY (product_id, warehouse_id)
);

INSERT INTO warehouses (name, city) VALUES
    ('Entrepôt Lille', 'Lille'),
    ('Entrepôt Paris', 'Paris');

INSERT INTO products (name, reference) VALUES
    ('Clavier mécanique', 'CLAV-001'),
    ('Souris sans fil', 'SOUR-001'),
    ('Écran 27 pouces', 'ECR-027');

INSERT INTO stock (product_id, warehouse_id, quantity) VALUES
    (1, 1, 25),
    (2, 1, 40),
    (3, 2, 12);
