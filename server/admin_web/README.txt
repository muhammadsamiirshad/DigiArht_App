Put the Flutter web build of the admin console here:
  cd app && flutter build web -t lib/main_admin.dart --base-href /console/ --dart-define-from-file=config/dev.json
  copy app/build/web/* to server/admin_web/
The server then serves it at https://<API_DOMAIN>/console/
