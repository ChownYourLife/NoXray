// Persian (fa) translations, keyed by the English text passed to tr(). One file per area of the app.
import 'fa_routing.dart';
import 'fa_servers.dart';
import 'fa_settings.dart';
import 'fa_state.dart';

final Map<String, String> faStrings = {...faSettings, ...faServers, ...faRouting, ...faState};
