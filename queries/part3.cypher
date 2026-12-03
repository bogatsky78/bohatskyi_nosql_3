// Запит 1. Фільми жанру Thriller із середнім рейтингом > 4.0 (мінімум 50 оцінок)
MATCH (g:Genre {name: 'Thriller'})<-[:HAS_GENRE]-(m:Movie)<-[r:RATED]-(:User)
WITH m, avg(r.rating) AS avgRating, count(r) AS numRatings
WHERE numRatings >= 50 AND avgRating > 4.0
RETURN m.title AS title, m.year AS year,
       round(avgRating, 3) AS avgRating, numRatings
ORDER BY avgRating DESC, numRatings DESC;

// Запит 2. Користувачі, які поставили оцінку 5 більш ніж 50 фільмам
MATCH (u:User)-[r:RATED]->(:Movie)
WHERE r.rating = 5
WITH u, count(r) AS fives
WHERE fives > 50
RETURN u.userId AS userId, u.gender AS gender, u.age AS age, fives
ORDER BY fives DESC
LIMIT 20;

// Запит 2b. Скільки всього таких користувачів
MATCH (u:User)-[r:RATED]->(:Movie)
WHERE r.rating = 5
WITH u, count(r) AS fives
WHERE fives > 50
RETURN count(u) AS usersWithMoreThan50Fives;

// Запит 3. Фільми, які обидва користувачі (userId=1 і userId=2) оцінили на 4 або 5
MATCH (u1:User {userId: 1})-[r1:RATED]->(m:Movie)<-[r2:RATED]-(u2:User {userId: 2})
WHERE r1.rating >= 4 AND r2.rating >= 4
RETURN m.title AS title, m.year AS year,
       r1.rating AS user1Rating, r2.rating AS user2Rating
ORDER BY title;

// Запит 4. Жанри зі стабільно високими оцінками
MATCH (g:Genre)<-[:HAS_GENRE]-(:Movie)<-[r:RATED]-(:User)
WITH g, avg(r.rating) AS avgRating, stDev(r.rating) AS stdRating,
     count(r) AS numRatings,
     sum(CASE WHEN r.rating >= 4 THEN 1 ELSE 0 END) AS highRatings
RETURN g.name AS genre,
       round(avgRating, 3) AS avgRating,
       round(stdRating, 3) AS stdRating,
       numRatings,
       round(100.0 * highRatings / numRatings, 1) AS pctHigh
ORDER BY avgRating DESC;

// Запит 5. Рекомендації для userId=1: «користувачі зі схожими смаками також дивилися»
MATCH (me:User {userId: 1})-[r:RATED]->(liked:Movie)
WHERE r.rating >= 4
WITH me, count(liked) AS myLikes
MATCH (me)-[r1:RATED]->(m:Movie)<-[r2:RATED]-(other:User)
WHERE r1.rating >= 4 AND r2.rating >= 4
WITH me, myLikes, other, count(m) AS shared
MATCH (other)-[r3:RATED]->(:Movie)
WHERE r3.rating >= 4
WITH me, other, shared, myLikes, count(r3) AS otherLikes
WITH me, other, shared, 1.0 * shared / (myLikes + otherLikes - shared) AS jaccard
ORDER BY jaccard DESC
LIMIT 30
MATCH (other)-[r:RATED]->(rec:Movie)
WHERE r.rating >= 4 AND NOT (me)-[:RATED]->(rec)
WITH rec, count(other) AS recommenders, sum(jaccard) AS score,
     avg(r.rating) AS avgFromSimilar
RETURN rec.title AS title, rec.year AS year, recommenders,
       round(score, 3) AS score, round(avgFromSimilar, 2) AS avgFromSimilar
ORDER BY score DESC
LIMIT 10;

// Запит 6. Найкоротший ланцюжок між двома користувачами через спільні фільми
UNWIND [[1, 2], [1, 6040], [4192, 947], [4192, 665]] AS pair
MATCH (a:User {userId: pair[0]}), (b:User {userId: pair[1]})
MATCH p = shortestPath((a)-[:RATED*..10]-(b))
RETURN pair[0] AS fromUser, pair[1] AS toUser, length(p) AS hops,
       [n IN nodes(p) | coalesce('User ' + toString(n.userId), n.title)] AS chain;

// Запит 6b. Те саме, але ланцюжок іде лише через оцінки 5 (спільне захоплення фільмом)
UNWIND [[1, 2], [4192, 947]] AS pair
MATCH (a:User {userId: pair[0]}), (b:User {userId: pair[1]})
MATCH p = shortestPath((a)-[:RATED*..10]-(b))
WHERE all(r IN relationships(p) WHERE r.rating = 5)
RETURN pair[0] AS fromUser, pair[1] AS toUser, length(p) AS hops,
       [n IN nodes(p) | coalesce('User ' + toString(n.userId), n.title)] AS chain;

// Запит 6c. Довжини найкоротших шляхів між 20 найізольованішими користувачами
MATCH (u:User)
WHERE COUNT { (u)-[:RATED]->() } <= 22
WITH u LIMIT 300
CALL {
  WITH u
  MATCH (u)-[:RATED]->(:Movie)<-[:RATED]-(o:User)
  RETURN count(DISTINCT o) AS reach2
}
WITH u, reach2
ORDER BY reach2 ASC
LIMIT 20
WITH collect(u) AS isolated
UNWIND isolated AS a
UNWIND isolated AS b
WITH a, b WHERE a.userId < b.userId
MATCH p = shortestPath((a)-[:RATED*..10]-(b))
RETURN length(p) AS hops, count(*) AS pairs
ORDER BY hops;
