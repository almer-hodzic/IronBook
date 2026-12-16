import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:ironbook_auth/ironbook_auth.dart';

import 'bearer_http_client.dart';

import '../app_config.dart';
import '../models/center.dart';
import '../models/paged_result.dart';
import '../models/member_profile.dart';
import '../models/group_training.dart';
import '../models/member_progress_log.dart';
import '../models/member_recommendations.dart';
import '../models/member_notification.dart';
import '../models/membership_checkout.dart';
import '../models/membership_plan.dart';
import '../models/my_membership.dart';
import '../models/trainer.dart';
import '../models/trainer_client_details.dart';
import '../models/trainer_dashboard_request.dart';
import '../models/training_report.dart';
import '../models/training_request.dart';
import '../models/training_preferences.dart';

class CenterApiException implements Exception {
  const CenterApiException(this.message, {this.statusCode, this.checkout});

  final String message;
  final int? statusCode;
  final MembershipCheckoutResult? checkout;

  @override
  String toString() => message;
}

class CenterApiService {
  CenterApiService({
    http.Client? client,
    String? apiBaseUrl,
    AccessTokenProvider? accessTokenProvider,
  }) : _client = client ?? http.Client(),
       _apiBaseUrl = apiBaseUrl ?? AppConfig.apiBaseUrl,
       _tokens = accessTokenProvider ?? SessionStore();

  final http.Client _client;
  final String _apiBaseUrl;
  final AccessTokenProvider _tokens;
  late final http.Client _authenticatedClient = BearerHttpClient(
    client: _client,
    accessTokenProvider: _tokens,
  );

  Future<MemberProfile> getMemberProfile() async {
    final response = await _get('/api/member/profile', authenticated: true);
    if (response.statusCode != 200) {
      throw CenterApiException(
        _readProblemMessage(
          response.body,
          'Your profile could not be loaded. Please try again.',
        ),
      );
    }
    return _parseMemberProfile(response.body);
  }

  Future<MemberProfile> updateMemberProfile({
    required String firstName,
    required String lastName,
    required String email,
    String? phoneNumber,
  }) async {
    final phone = phoneNumber?.trim();
    final response = await _put('/api/member/profile', {
      'firstName': firstName.trim(),
      'lastName': lastName.trim(),
      'email': email.trim(),
      'phoneNumber': phone == null || phone.isEmpty ? null : phone,
    }, authenticated: true);
    if (response.statusCode != 200) {
      throw CenterApiException(
        _readProblemMessage(
          response.body,
          'Your profile could not be saved. Please try again.',
        ),
      );
    }
    return _parseMemberProfile(response.body);
  }

  MemberProfile _parseMemberProfile(String body) {
    try {
      return MemberProfile.fromJson(_readObject(_decodeJson(body)));
    } on FormatException catch (error) {
      throw CenterApiException(error.message);
    }
  }

  Future<PagedResult<TrainingRequestResult>> getMyTrainings({
    String? status,
    int pageNumber = 1,
    int pageSize = 20,
  }) async {
    final path = Uri(
      path: '/api/member/my-trainings',
      queryParameters: {
        'pageNumber': '$pageNumber',
        'pageSize': '$pageSize',
        'status': ?status,
      },
    ).toString();
    final response = await _get(path, authenticated: true);
    if (response.statusCode != 200) {
      throw const CenterApiException('My trainings could not be loaded.');
    }
    return _parsePage(response.body, TrainingRequestResult.fromJson);
  }

  PagedResult<T> _parsePage<T>(
    String body,
    T Function(Map<String, dynamic>) parseItem,
  ) {
    try {
      // Preserve the server's deterministic order across pages.
      return PagedResult.fromJson(_decodeJson(body), parseItem);
    } on FormatException catch (error) {
      throw CenterApiException(error.message);
    }
  }

  Future<TrainingRequestResult> cancelMyTraining(int id) async {
    final response = await _post(
      '/api/member/my-trainings/$id/cancel',
      {},
      authenticated: true,
    );
    if (response.statusCode == 404) {
      throw const CenterApiException(
        'This training request is no longer available. Refresh your trainings.',
      );
    }
    if (response.statusCode == 409) {
      throw const CenterApiException(
        'This training can no longer be cancelled. Refresh your trainings.',
      );
    }
    if (response.statusCode != 200) {
      throw const CenterApiException(
        'Training could not be cancelled. Please try again.',
      );
    }
    try {
      final training = TrainingRequestResult.fromJson(
        _readObject(_decodeJson(response.body)),
      );
      if (training.id != id || training.status != 'Cancelled') {
        throw const FormatException(
          'The API did not confirm this training as cancelled.',
        );
      }
      return training;
    } on FormatException catch (error) {
      throw CenterApiException(error.message);
    }
  }

  Future<PagedResult<MemberNotification>> getMemberNotifications({
    int pageNumber = 1,
    int pageSize = 20,
  }) async {
    final path = Uri(
      path: '/api/member/notifications',
      queryParameters: {'pageNumber': '$pageNumber', 'pageSize': '$pageSize'},
    ).toString();
    final response = await _get(path, authenticated: true);
    if (response.statusCode != 200) {
      throw const CenterApiException('Notifications could not be loaded.');
    }
    return _parsePage(response.body, MemberNotification.fromJson);
  }

  // The existing home badge represents all unread notifications, not just page 1.
  Future<int> getUnreadNotificationCount({
    bool Function()? shouldContinue,
  }) async {
    var number = 1;
    var unread = 0;
    while (true) {
      if (shouldContinue != null && !shouldContinue()) {
        throw const CenterApiException('Notification refresh was stopped.');
      }
      final page = await getMemberNotifications(
        pageNumber: number,
        pageSize: 100,
      );
      unread += page.items.where((item) => !item.isRead).length;
      if (number >= page.totalPages) return unread;
      number++;
    }
  }

  Future<MemberNotification> markNotificationRead(int id) async {
    final response = await _put(
      '/api/member/notifications/$id/read',
      {},
      authenticated: true,
    );
    if (response.statusCode == 404) {
      throw const CenterApiException(
        'This notification is no longer available. Refresh the list.',
      );
    }
    if (response.statusCode != 200) {
      throw const CenterApiException(
        'Notification could not be marked as read. Tap to retry.',
      );
    }
    try {
      final notification = MemberNotification.fromJson(
        _readObject(_decodeJson(response.body)),
      );
      if (notification.id != id || !notification.isRead) {
        throw const FormatException(
          'The API did not confirm this notification as read.',
        );
      }
      return notification;
    } on FormatException catch (error) {
      throw CenterApiException(error.message);
    }
  }

  Future<MemberRecommendations> getRecommendationsForCenter(
    int centerId,
  ) async {
    final response = await _get(
      '/api/member/centers/$centerId/recommendations',
      authenticated: true,
    );
    if (response.statusCode == 404) {
      throw const CenterApiException(
        'Recommendations are unavailable for this center or member.',
      );
    }
    if (response.statusCode != 200) {
      throw const CenterApiException('Recommendations could not be loaded.');
    }
    try {
      final recommendations = MemberRecommendations.fromJson(
        _readObject(_decodeJson(response.body)),
      );
      if (recommendations.centerId != centerId) {
        throw const FormatException(
          'Recommendations do not match the selected center.',
        );
      }
      return recommendations;
    } on FormatException catch (error) {
      throw CenterApiException(error.message);
    }
  }

  Future<TrainingPreferences?> getTrainingPreferences() async {
    final response = await _get(
      '/api/member/training-preferences',
      authenticated: true,
    );
    if (response.statusCode == 404) return null;
    if (response.statusCode != 200) {
      throw const CenterApiException(
        'Training preferences could not be loaded.',
      );
    }
    return _readTrainingPreferences(response.body);
  }

  Future<TrainingPreferences> saveTrainingPreferences(
    TrainingPreferences preferences,
  ) async {
    final response = await _put(
      '/api/member/training-preferences',
      preferences.toJson(),
      authenticated: true,
    );
    if (response.statusCode == 404) {
      throw const CenterApiException('The active member could not be found.');
    }
    if (response.statusCode != 200) {
      throw CenterApiException(
        _readProblemMessage(
          response.body,
          'Training preferences could not be saved. Please try again.',
        ),
      );
    }
    return _readTrainingPreferences(response.body);
  }

  TrainingPreferences _readTrainingPreferences(String body) {
    try {
      return TrainingPreferences.fromJson(_readObject(_decodeJson(body)));
    } on FormatException catch (error) {
      throw CenterApiException(error.message);
    }
  }

  Future<http.Response> _put(
    String path,
    Map<String, Object?> body, {
    bool authenticated = false,
  }) async {
    final baseUrl = _apiBaseUrl.trim();
    if (baseUrl.isEmpty) {
      throw const CenterApiException('API_BASE_URL is not configured.');
    }
    try {
      final uri = Uri.parse(baseUrl).resolve(path);
      final response = await (authenticated ? _authenticatedClient : _client)
          .put(
            uri,
            headers: const {'Content-Type': 'application/json'},
            body: jsonEncode(body),
          )
          .timeout(const Duration(seconds: 15));
      return _checkAuthentication(response, authenticated);
    } on AuthenticationRequiredException {
      throw const CenterApiException(
        'Please log in to continue.',
        statusCode: 401,
      );
    } on FormatException {
      throw const CenterApiException('API_BASE_URL is not a valid URL.');
    } on TimeoutException {
      throw const CenterApiException(
        'The IronBook API did not respond in time.',
      );
    } on http.ClientException {
      throw const CenterApiException('Unable to connect to the IronBook API.');
    }
  }

  Future<PagedResult<MemberProgressLog>> getMemberProgressLog({
    int pageNumber = 1,
    int pageSize = 20,
    DateTime? fromDate,
    DateTime? toDate,
  }) async {
    // Filters are calendar dates, so preserve the selected day without UTC conversion.
    String dateOnly(DateTime date) =>
        '${date.year.toString().padLeft(4, '0')}-'
        '${date.month.toString().padLeft(2, '0')}-'
        '${date.day.toString().padLeft(2, '0')}';
    final query = <String, String>{
      'pageNumber': '$pageNumber',
      'pageSize': '$pageSize',
      if (fromDate != null) 'fromDate': dateOnly(fromDate),
      if (toDate != null) 'toDate': dateOnly(toDate),
    };
    final path = Uri(
      path: '/api/member/progress-log',
      queryParameters: query.isEmpty ? null : query,
    ).toString();
    final response = await _get(path, authenticated: true);
    if (response.statusCode != 200) {
      throw const CenterApiException('Progress log could not be loaded.');
    }

    return _parsePage(response.body, MemberProgressLog.fromJson);
  }

  Future<List<FitnessCenter>> getCenters() async {
    final response = await _get('/api/centers');

    if (response.statusCode != 200) {
      throw CenterApiException('Centers could not be loaded.');
    }

    final decoded = _decodeJson(response.body);
    if (decoded is! List) {
      throw const CenterApiException(
        'Centers response was not in the expected format.',
      );
    }

    try {
      return decoded
          .map((item) => FitnessCenter.fromJson(_readObject(item)))
          .toList(growable: false);
    } on FormatException catch (error) {
      throw CenterApiException(error.message);
    }
  }

  Future<FitnessCenter> getCenter(int id) async {
    final response = await _get('/api/centers/$id');

    if (response.statusCode == 404) {
      throw const CenterApiException('Center was not found.');
    }

    if (response.statusCode != 200) {
      throw const CenterApiException('Center details could not be loaded.');
    }

    try {
      return FitnessCenter.fromJson(_readObject(_decodeJson(response.body)));
    } on FormatException catch (error) {
      throw CenterApiException(error.message);
    }
  }

  Future<List<MembershipPlan>> getMembershipPlansForCenter(int centerId) async {
    final response = await _get('/api/centers/$centerId/membership-plans');

    if (response.statusCode != 200) {
      throw const CenterApiException('Membership plans could not be loaded.');
    }

    final decoded = _decodeJson(response.body);
    if (decoded is! List) {
      throw const CenterApiException(
        'Membership plans response was not in the expected format.',
      );
    }

    try {
      return decoded
          .map((item) => MembershipPlan.fromJson(_readObject(item)))
          .toList(growable: false);
    } on FormatException catch (error) {
      throw CenterApiException(error.message);
    }
  }

  Future<MembershipPlan> getMembershipPlanForCenter(
    int centerId,
    int planId,
  ) async {
    final response = await _get(
      '/api/centers/$centerId/membership-plans/$planId',
    );

    if (response.statusCode == 404) {
      throw const CenterApiException(
        'Membership plan is not available for this center.',
      );
    }

    if (response.statusCode != 200) {
      throw const CenterApiException(
        'Membership plan details could not be loaded.',
      );
    }

    try {
      return MembershipPlan.fromJson(_readObject(_decodeJson(response.body)));
    } on FormatException catch (error) {
      throw CenterApiException(error.message);
    }
  }

  Future<PagedResult<GroupTraining>> getGroupTrainingsForCenter(
    int centerId, {
    String? search,
    int pageNumber = 1,
    int pageSize = 20,
  }) async {
    final query = search?.trim();
    final path = Uri(
      path: '/api/centers/$centerId/group-trainings',
      queryParameters: {
        'pageNumber': '$pageNumber',
        'pageSize': '$pageSize',
        if (query != null && query.isNotEmpty) 'search': query,
      },
    ).toString();
    final response = await _get(path, authenticated: true);
    if (response.statusCode != 200) {
      throw const CenterApiException('Group trainings could not be loaded.');
    }
    return _parsePage(response.body, GroupTraining.fromJson);
  }

  Future<GroupTraining> getGroupTrainingForCenter(
    int centerId,
    int groupTrainingId,
  ) async {
    final response = await _get(
      '/api/centers/$centerId/group-trainings/$groupTrainingId',
      authenticated: true,
    );

    if (response.statusCode == 404) {
      throw const CenterApiException(
        'Group training is not available for this center.',
      );
    }

    if (response.statusCode != 200) {
      throw const CenterApiException(
        'Group training details could not be loaded.',
      );
    }

    try {
      return GroupTraining.fromJson(_readObject(_decodeJson(response.body)));
    } on FormatException catch (error) {
      throw CenterApiException(error.message);
    }
  }

  Future<GroupTrainingEnrollment> enrollGroupTraining({
    required int centerId,
    required int groupTrainingId,
  }) async {
    final response = await _post(
      '/api/centers/$centerId/group-trainings/$groupTrainingId/enroll',
      {},
      authenticated: true,
    );

    if (response.statusCode == 200 || response.statusCode == 201) {
      try {
        return GroupTrainingEnrollment.fromJson(
          _readObject(_decodeJson(response.body)),
        );
      } on FormatException catch (error) {
        throw CenterApiException(error.message);
      }
    }

    if (response.statusCode == 400 ||
        response.statusCode == 404 ||
        response.statusCode == 409) {
      throw CenterApiException(
        _readProblemMessage(
          response.body,
          'Group training enrollment was rejected.',
          includeMessage: true,
        ),
      );
    }

    throw const CenterApiException(
      'Group training enrollment could not be completed.',
    );
  }

  Future<List<Trainer>> getTrainersForCenter(
    int centerId, {
    String? search,
  }) async {
    final query = search?.trim();
    final path = query == null || query.isEmpty
        ? '/api/centers/$centerId/trainers'
        : '/api/centers/$centerId/trainers?search=${Uri.encodeQueryComponent(query)}';
    final response = await _get(path);

    if (response.statusCode != 200) {
      throw const CenterApiException('Trainers could not be loaded.');
    }

    final decoded = _decodeJson(response.body);
    if (decoded is! List) {
      throw const CenterApiException(
        'Trainers response was not in the expected format.',
      );
    }

    try {
      return decoded
          .map((item) => Trainer.fromJson(_readObject(item)))
          .toList(growable: false);
    } on FormatException catch (error) {
      throw CenterApiException(error.message);
    }
  }

  Future<Trainer> getTrainerForCenter(int centerId, int trainerId) async {
    final response = await _get('/api/centers/$centerId/trainers/$trainerId');

    if (response.statusCode == 404) {
      throw const CenterApiException(
        'Trainer is not available for this center.',
      );
    }

    if (response.statusCode != 200) {
      throw const CenterApiException('Trainer details could not be loaded.');
    }

    try {
      return Trainer.fromJson(_readObject(_decodeJson(response.body)));
    } on FormatException catch (error) {
      throw CenterApiException(error.message);
    }
  }

  Future<List<TrainingAvailabilityDay>> getTrainerAvailability({
    required int centerId,
    required int trainerId,
    DateTime? startDate,
  }) async {
    final query = startDate == null
        ? ''
        : '?startDate=${_formatDateOnly(startDate)}';
    final response = await _get(
      '/api/centers/$centerId/trainers/$trainerId/availability$query',
      authenticated: true,
    );

    if (response.statusCode == 404) {
      throw const CenterApiException(
        'Trainer availability is not available for this center.',
      );
    }

    if (response.statusCode != 200) {
      throw const CenterApiException(
        'Trainer availability could not be loaded.',
      );
    }

    final decoded = _decodeJson(response.body);
    if (decoded is! List) {
      throw const CenterApiException(
        'Trainer availability response was not in the expected format.',
      );
    }

    try {
      return decoded
          .map((item) => TrainingAvailabilityDay.fromJson(_readObject(item)))
          .toList(growable: false);
    } on FormatException catch (error) {
      throw CenterApiException(error.message);
    }
  }

  Future<TrainingRequestResult> createTrainingRequest({
    required int centerId,
    required int trainerId,
    required DateTime requestedStartAt,
    String? fitnessGoal,
    String? note,
  }) async {
    final response = await _post(
      '/api/centers/$centerId/trainers/$trainerId/training-requests',
      {
        'requestedStartAt': requestedStartAt.toUtc().toIso8601String(),
        'fitnessGoal': fitnessGoal,
        'note': note,
      },
      authenticated: true,
    );

    if (response.statusCode == 200 || response.statusCode == 201) {
      try {
        return TrainingRequestResult.fromJson(
          _readObject(_decodeJson(response.body)),
        );
      } on FormatException catch (error) {
        throw CenterApiException(error.message);
      }
    }

    if (response.statusCode == 400 ||
        response.statusCode == 404 ||
        response.statusCode == 409) {
      throw CenterApiException(
        _readProblemMessage(response.body, 'Training request was rejected.'),
      );
    }

    throw const CenterApiException('Training request could not be submitted.');
  }

  Future<PagedResult<TrainerDashboardRequest>> getTrainerDashboardRequests({
    int pageNumber = 1,
    int pageSize = 20,
  }) async {
    final path = Uri(
      path: '/api/trainer/dashboard/coaching-requests',
      queryParameters: {'pageNumber': '$pageNumber', 'pageSize': '$pageSize'},
    ).toString();
    final response = await _get(path, authenticated: true);

    if (response.statusCode != 200) {
      throw CenterApiException(
        'Trainer dashboard requests could not be loaded.',
        statusCode: response.statusCode,
      );
    }

    return _parsePage(response.body, TrainerDashboardRequest.fromJson);
  }

  Future<TrainerClientDetails> getTrainerClientDetails(int requestId) async {
    final response = await _get(
      '/api/trainer/dashboard/coaching-requests/$requestId',
      authenticated: true,
    );

    if (response.statusCode == 404) {
      throw CenterApiException(
        'Client details could not be found.',
        statusCode: response.statusCode,
      );
    }

    if (response.statusCode != 200) {
      throw CenterApiException(
        'Client details could not be loaded.',
        statusCode: response.statusCode,
      );
    }

    try {
      return TrainerClientDetails.fromJson(
        _readObject(_decodeJson(response.body)),
      );
    } on FormatException catch (error) {
      throw CenterApiException(error.message);
    }
  }

  Future<TrainingReport> createTrainingReport({
    required int trainingRequestId,
    required DateTime trainingDate,
    String? notes,
    required List<Map<String, Object?>> exercises,
  }) async {
    final response = await _post('/api/trainer/training-reports', {
      'trainingRequestId': trainingRequestId,
      'trainingDate': trainingDate.toUtc().toIso8601String(),
      'notes': notes,
      'exercises': exercises,
    }, authenticated: true);

    if (response.statusCode == 201) {
      try {
        return TrainingReport.fromJson(_readObject(_decodeJson(response.body)));
      } on FormatException catch (error) {
        throw CenterApiException(error.message);
      }
    }

    if (response.statusCode == 400 ||
        response.statusCode == 404 ||
        response.statusCode == 409) {
      throw CenterApiException(
        _readProblemMessage(response.body, 'Training report was rejected.'),
        statusCode: response.statusCode,
      );
    }

    throw CenterApiException(
      'Training report could not be saved.',
      statusCode: response.statusCode,
    );
  }

  Future<MembershipCheckoutResult> checkoutMembership({
    required int centerId,
    required int membershipPlanId,
    required MembershipCheckoutPaymentMethod paymentMethod,
  }) async {
    final response = await _post('/api/memberships/checkout', {
      'centerId': centerId,
      'membershipPlanId': membershipPlanId,
      'paymentMethod': paymentMethod.apiValue,
    }, authenticated: true);

    if (response.statusCode == 200 || response.statusCode == 201) {
      try {
        return MembershipCheckoutResult.fromJson(
          _readObject(_decodeJson(response.body)),
        );
      } on FormatException catch (error) {
        throw CenterApiException(error.message);
      }
    }

    if (paymentMethod == MembershipCheckoutPaymentMethod.reception) {
      throw CenterApiException(
        response.statusCode == 400 || response.statusCode == 409
            ? _readProblemMessage(
                response.body,
                'Membership checkout was rejected.',
              )
            : 'Membership checkout could not be completed.',
        statusCode: response.statusCode,
      );
    }
    throw _cardPaymentError(
      response,
      'Membership checkout could not be completed.',
    );
  }

  Future<MembershipCheckoutResult> resumeCardPayment(int membershipId) =>
      _cardPaymentRequest('/api/memberships/$membershipId/card-payment');

  Future<MembershipCheckoutResult> completeCardPayment(int membershipId) =>
      _cardPaymentRequest('/api/memberships/$membershipId/complete-card');

  Future<MembershipCheckoutResult> _cardPaymentRequest(String path) async {
    final response = await _post(path, null, authenticated: true);
    if (response.statusCode == 200 || response.statusCode == 202) {
      try {
        return MembershipCheckoutResult.fromJson(
          _readObject(_decodeJson(response.body)),
        );
      } on FormatException {
        throw const CenterApiException(
          'API returned invalid Card payment data.',
        );
      }
    }
    throw _cardPaymentError(
      response,
      'Card payment could not be verified. Please try again.',
    );
  }

  CenterApiException _cardPaymentError(
    http.Response response,
    String fallback,
  ) {
    MembershipCheckoutResult? checkout;
    var message = _readProblemMessage(response.body, fallback);
    try {
      final json = _readObject(_decodeJson(response.body));
      if (json['message'] is String) message = json['message'] as String;
      if (json['checkout'] is Map<String, dynamic>) {
        checkout = MembershipCheckoutResult.fromJson(json['checkout']);
      }
    } on FormatException {
      // A malformed error must not discard the HTTP status or expose provider data.
    } on CenterApiException {
      // Retain the existing safe fallback.
    }
    return CenterApiException(
      message,
      statusCode: response.statusCode,
      checkout: checkout,
    );
  }

  Future<MyMembership?> getMyMembership() async {
    final response = await _get('/api/memberships/my', authenticated: true);

    if (response.statusCode == 404) {
      return null;
    }

    if (response.statusCode != 200) {
      throw const CenterApiException('Membership details could not be loaded.');
    }

    try {
      return MyMembership.fromJson(_readObject(_decodeJson(response.body)));
    } on FormatException catch (error) {
      throw CenterApiException(error.message);
    }
  }

  Future<CheckInValidationResult> validateCheckIn({
    required String qrAccessToken,
    required int centerId,
  }) async {
    final response = await _post('/api/check-ins/validate', {
      'qrAccessToken': qrAccessToken,
      'centerId': centerId,
    });

    if (response.statusCode == 200) {
      try {
        return CheckInValidationResult.fromJson(
          _readObject(_decodeJson(response.body)),
        );
      } on FormatException catch (error) {
        throw CenterApiException(error.message);
      }
    }

    if (response.statusCode == 400 ||
        response.statusCode == 404 ||
        response.statusCode == 409) {
      throw CenterApiException(
        _readProblemMessage(response.body, 'Check-in validation was rejected.'),
      );
    }

    throw const CenterApiException(
      'Check-in validation could not be completed.',
    );
  }

  Future<http.Response> _get(String path, {bool authenticated = false}) async {
    final baseUrl = _apiBaseUrl.trim();
    if (baseUrl.isEmpty) {
      throw const CenterApiException('API_BASE_URL is not configured.');
    }

    final uri = Uri.parse(baseUrl).resolve(path);

    try {
      final response = await (authenticated ? _authenticatedClient : _client)
          .get(uri)
          .timeout(const Duration(seconds: 15));
      return _checkAuthentication(response, authenticated);
    } on AuthenticationRequiredException {
      throw const CenterApiException(
        'Please log in to continue.',
        statusCode: 401,
      );
    } on FormatException {
      throw const CenterApiException('API_BASE_URL is not a valid URL.');
    } on TimeoutException {
      throw const CenterApiException(
        'The IronBook API did not respond in time.',
      );
    } on http.ClientException {
      throw const CenterApiException('Unable to connect to the IronBook API.');
    }
  }

  http.Response _checkAuthentication(
    http.Response response,
    bool authenticated,
  ) {
    if (authenticated && response.statusCode == 401) {
      throw const CenterApiException(
        'Your session was not accepted. Please log in again.',
        statusCode: 401,
      );
    }
    return response;
  }

  Future<http.Response> _post(
    String path,
    Map<String, Object?>? body, {
    bool authenticated = false,
  }) async {
    final baseUrl = _apiBaseUrl.trim();
    if (baseUrl.isEmpty) {
      throw const CenterApiException('API_BASE_URL is not configured.');
    }

    final uri = Uri.parse(baseUrl).resolve(path);

    try {
      final response = await (authenticated ? _authenticatedClient : _client)
          .post(
            uri,
            headers: body == null
                ? null
                : const {'Content-Type': 'application/json'},
            body: body == null ? null : jsonEncode(body),
          )
          .timeout(const Duration(seconds: 15));
      return _checkAuthentication(response, authenticated);
    } on AuthenticationRequiredException {
      throw const CenterApiException(
        'Please log in to continue.',
        statusCode: 401,
      );
    } on FormatException {
      throw const CenterApiException('API_BASE_URL is not a valid URL.');
    } on TimeoutException {
      throw const CenterApiException(
        'The IronBook API did not respond in time.',
      );
    } on http.ClientException {
      throw const CenterApiException('Unable to connect to the IronBook API.');
    }
  }

  Object? _decodeJson(String body) {
    try {
      return jsonDecode(body);
    } on FormatException {
      throw const CenterApiException('API returned malformed JSON.');
    }
  }

  Map<String, dynamic> _readObject(Object? value) {
    if (value is Map<String, dynamic>) {
      return value;
    }

    throw const CenterApiException('API returned an unexpected JSON shape.');
  }

  String _readProblemMessage(
    String body,
    String fallback, {
    bool includeMessage = false,
  }) {
    try {
      final decoded = _decodeJson(body);
      if (decoded is! Map<String, dynamic>) {
        return fallback;
      }

      final errors = decoded['errors'];
      if (errors is Map<String, dynamic>) {
        for (final value in errors.values) {
          if (value is List && value.isNotEmpty) {
            final first = value.first;
            if (first is String && first.trim().isNotEmpty) {
              return first.trim();
            }
          }
        }
      }

      final detail = decoded['detail'];
      if (detail is String && detail.trim().isNotEmpty) {
        return detail.trim();
      }

      final title = decoded['title'];
      if (title is String && title.trim().isNotEmpty) {
        return title.trim();
      }

      final message = decoded['message'];
      if (includeMessage && message is String && message.trim().isNotEmpty) {
        return message.trim();
      }
    } on CenterApiException {
      return fallback;
    }

    return fallback;
  }

  String _formatDateOnly(DateTime value) {
    String two(int number) => number.toString().padLeft(2, '0');
    final utc = value.toUtc();
    return '${utc.year}-${two(utc.month)}-${two(utc.day)}';
  }
}
