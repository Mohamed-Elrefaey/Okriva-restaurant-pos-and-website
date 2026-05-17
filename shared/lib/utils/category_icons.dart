import 'package:flutter/material.dart';

class CategoryIcons {
  static IconData getIconForCategory(
      String categoryNameAr, String categoryNameEn) {
    final name = (categoryNameAr + categoryNameEn).toLowerCase();

    if (name.contains('بيتزا') || name.contains('pizza')) {
      return Icons.local_pizza;
    }
    if (name.contains('مقبلات') || name.contains('appetizer')) {
      return Icons.tapas;
    }
    if (name.contains('وجبات') || name.contains('meal')) {
      return Icons.lunch_dining;
    }
    if (name.contains('مشروبات') || name.contains('drink')) {
      return Icons.local_drink;
    }
    if (name.contains('حلويات') || name.contains('dessert')) {
      return Icons.icecream;
    }
    if (name.contains('سلطات') || name.contains('salad')) {
      return Icons.emoji_food_beverage;
    }
    if (name.contains('برجر') || name.contains('burger')) {
      return Icons.lunch_dining;
    }
    if (name.contains('ساندوتش') || name.contains('sandwich')) {
      return Icons.dinner_dining;
    }
    if (name.contains('شاورما') || name.contains('shawarma')) {
      return Icons.kebab_dining;
    }
    if (name.contains('مكرونات') || name.contains('pasta')) {
      return Icons.restaurant;
    }
    if (name.contains('سمك') || name.contains('fish')) {
      return Icons.set_meal;
    }
    if (name.contains('دجاج') || name.contains('chicken')) {
      return Icons.emoji_food_beverage;
    }
    if (name.contains('لحوم') || name.contains('meat')) {
      return Icons.restaurant;
    }
    if (name.contains('عربي') || name.contains('arabic')) {
      return Icons.restaurant_menu;
    }
    if (name.contains('فتة') || name.contains('fatta')) {
      return Icons.dining;
    }
    if (name.contains('كريب') || name.contains('crepe')) {
      return Icons.breakfast_dining;
    }

    return Icons.restaurant_menu;
  }

  static Color getIconColor(String categoryNameAr, String categoryNameEn) {
    final name = (categoryNameAr + categoryNameEn).toLowerCase();

    if (name.contains('بيتزا') || name.contains('pizza')) {
      return Colors.orange;
    }
    if (name.contains('مقبلات') || name.contains('appetizer')) {
      return Colors.green;
    }
    if (name.contains('وجبات') || name.contains('meal')) {
      return Colors.red;
    }
    if (name.contains('مشروبات') || name.contains('drink')) {
      return Colors.blue;
    }
    if (name.contains('حلويات') || name.contains('dessert')) {
      return Colors.pink;
    }
    if (name.contains('برجر') || name.contains('burger')) {
      return Colors.deepOrange;
    }
    if (name.contains('شاورما') || name.contains('shawarma')) {
      return Colors.brown;
    }

    return Colors.grey.shade700;
  }
}
