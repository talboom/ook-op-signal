FROM nginx:stable-alpine
COPY nginx.conf /etc/nginx/conf.d/default.conf
# Named one by one: analytics.php and helpers/ are not part of the site.
COPY index.html waaromSignal.html robots.txt /usr/share/nginx/html/
COPY css /usr/share/nginx/html/css
COPY images /usr/share/nginx/html/images
COPY javascript /usr/share/nginx/html/javascript
# The commit, which /health answers with (infra/scripts/release.sh).
ARG APP_VERSION=dev
RUN printf '{"version":"%s"}\n' "$APP_VERSION" > /usr/share/nginx/html/health.json
EXPOSE 8080
