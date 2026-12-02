import 'analytics_screen_catalog.dart';

class AnalyticsFeatureCatalog {
  // Features conocidas
  static const activityRecommendations = 'activity_recommendations';
  static const friendAvailability = 'friend_availability';
  static const activityJoining = 'activity_joining';
  static const createActivity = 'create_activity';

  static const activityComparison = 'activity_comparison';
  static const openComparison = activityComparison;
  static const compareActivities = activityComparison;

  static const viewJoinedActivities = 'joined_activities';

  static const activityDetail = 'activity_detail';

  static const viewActivityReminders = 'activity_reminder';
  static const activityCreation = 'activity_creation';
  static const calendarSync = 'calendar_sync';
  static const profileAvatar = 'profile_avatar';

  // Acciones dentro de las features
  static const loadRecommendationsAction = 'load_recommendations';
  static const selectRecommendationAction = 'select_recommendation';
  static const viewAvailabilityAction = 'view_availability';
  static const joinRecommendedActivityAction ='join_recommended_activity';

  static const createActivityAction = 'create_activity';
  static const openComparisonAction = 'open_activity_comparison';
  static const compareActivitiesAction = 'compare_activities';

  static const viewJoinedActivitiesAction = 'view_joined_activities';

  static const openActivityDetailAction = 'open_activity_detail';

  static const viewActivityRemindersAction = 'view_activity_reminders';
  static const updateActivityReminderAction = 'update_activity_reminder';
  static const openActivityCreationAction = 'open_activity_creation';
  static const connectCalendarAction = 'connect_google_calendar';
  static const refreshCalendarAction = 'refresh_google_calendar';
  static const takeAvatarPhotoAction = 'take_avatar_photo';
  static const selectAvatarFromGalleryAction = 'select_avatar_from_gallery';

  // Screens donde las features se cargan
  static const activityRecommendationsScreen =
      AnalyticsScreenCatalog.home;
  static const friendAvailabilityScreen =
      AnalyticsScreenCatalog.friendAvailability;
  static const activityJoiningScreen =
      AnalyticsScreenCatalog.home;
  static const createActivityScreen =
      AnalyticsScreenCatalog.activityCreate;
  static const compareActivitiesScreen =
      AnalyticsScreenCatalog.activityType;
  static const viewJoinedActivitiesScreen =
      AnalyticsScreenCatalog.myJoinedActivities;
  static const viewActivityRemindersScreen =
      AnalyticsScreenCatalog.activityReminders;
}