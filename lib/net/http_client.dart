import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';

/// How long a connection may take to be made.
const connectTimeout = Duration(seconds: 10);

/// A client for the app's requests, which gives up a connection not made
/// within [connectTimeout]. An abort reaches a request only once it is
/// connected (`http` 1.6), so without this a connection that hangs never
/// ends, and neither does whatever waits for the request to settle.
http.Client appHttpClient() =>
    IOClient(HttpClient()..connectionTimeout = connectTimeout);
