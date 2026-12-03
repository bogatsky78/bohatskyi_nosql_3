// Крок 1. Вузли з найбільшим ступенем (усі лейбли, усі типи ребер)
MATCH (n)
WITH n, labels(n)[0] AS label, COUNT { (n)--() } AS degree
RETURN label,
       coalesce(n.title, n.name, 'User ' + toString(n.userId)) AS node,
       degree
ORDER BY degree DESC
LIMIT 15;

// Крок 2. Розподіл ступенів за лейблами: середнє, медіана, перцентилі, максимум
MATCH (n)
WITH labels(n)[0] AS label, COUNT { (n)--() } AS degree
RETURN label,
       count(*) AS nodes,
       round(avg(degree), 1) AS avgDegree,
       percentileDisc(degree, 0.5) AS median,
       percentileDisc(degree, 0.99) AS p99,
       max(degree) AS maxDegree
ORDER BY maxDegree DESC;

// Крок 3. Супервузли серед фільмів і користувачів: ступінь > 10 × медіани свого лейбла
MATCH (n) WHERE n:Movie OR n:User
WITH labels(n)[0] AS label, n, COUNT { (n)-[:RATED]-() } AS degree
WITH label, percentileDisc(degree, 0.5) AS median, collect({n: n, degree: degree}) AS rows
UNWIND rows AS row
WITH label, median, row WHERE row.degree > 10 * median
RETURN label, median, count(*) AS supernodes, max(row.degree) AS maxDegree;

// Крок 4. Жанри: прямі ребра HAS_GENRE і кількість оцінок, які стоять за жанром (2 хопи)
MATCH (g:Genre)<-[:HAS_GENRE]-(m:Movie)
WITH g, count(m) AS movies, sum(COUNT { (m)<-[:RATED]-() }) AS ratingsBehind
RETURN g.name AS genre, movies, ratingsBehind
ORDER BY movies DESC;

// Крок 5. Ціна супервузла: однаковий запит для супервузла і звичайного вузла
PROFILE
MATCH (g:Genre {name: 'Drama'})<-[:HAS_GENRE]-(m:Movie)<-[r:RATED]-(u:User)
RETURN count(DISTINCT u) AS users;

PROFILE
MATCH (g:Genre {name: 'Film-Noir'})<-[:HAS_GENRE]-(m:Movie)<-[r:RATED]-(u:User)
RETURN count(DISTINCT u) AS users;

PROFILE
MATCH (:Movie {movieId: 2858})<-[:RATED]-(u:User)-[:RATED]->(other:Movie)
RETURN count(DISTINCT other) AS coRatedMovies;

PROFILE
MATCH (:Movie {movieId: 1598})<-[:RATED]-(u:User)-[:RATED]->(other:Movie)
RETURN count(DISTINCT other) AS coRatedMovies;

PROFILE
MATCH (:User {userId: 4169})-[:RATED]->(m:Movie)<-[:RATED]-(other:User)
RETURN count(DISTINCT other) AS neighbours;

PROFILE
MATCH (:User {userId: 40})-[:RATED]->(m:Movie)<-[:RATED]-(other:User)
RETURN count(DISTINCT other) AS neighbours;
